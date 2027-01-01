import SwiftUI
import WebKit

/// Display YouTube's own results. Only the browser's public address is used for selection.
enum YouTubeSearch {
    static func url(for text: String) -> URL? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "m.youtube.com"
        url.path = "/results"
        url.queryItems = [URLQueryItem(name: "search_query", value: query)]
        // Form-style query parsers interpret a literal plus as a space.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url
    }

    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
                "youtu.be", "consent.youtube.com", "consent.google.com"].contains(host)
    }

    static func videoID(at url: URL?) -> String? {
        guard let url, allows(url) else { return nil }
        return BackingTrack.youtubeID(url.absoluteString)
    }
}

@MainActor @Observable
final class SearchBrowser: NSObject, WKNavigationDelegate {
    typealias Load = @MainActor (WKWebView, URLRequest) -> AnyObject?
    /// The words in the search field, and those last sent to YouTube.
    var query = ""
    private(set) var searched: String?
    private(set) var loading = false
    private(set) var videoID: String?
    private(set) var canGoBack = false
    private(set) var failure: String?
    @ObservationIgnored private var address: NSKeyValueObservation?
    @ObservationIgnored private let limit: Duration
    @ObservationIgnored private let load: Load
    /// Ends the wait for an answer to the last search.
    @ObservationIgnored private(set) var deadline: Task<Void, Never>?
    /// The page being waited for. Whatever an earlier one still reports is ignored.
    @ObservationIgnored private var latest: AnyObject?
    @ObservationIgnored private var answered = false

    init(query: String = "", limit: Duration = .seconds(9), load: @escaping Load = { $0.load($1) }) {
        self.limit = limit
        self.load = load
        super.init()
        self.query = query
    }

    /// Made for the first search, not before.
    @ObservationIgnored private(set) lazy var web: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        // YouTube also navigates within the current document, without didFinish.
        self.address = web.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateAddress() }
        }
        return web
    }()

    /// Every search, the first or a repeated one, sends what the field says now and only with consent.
    func search() throws {
        guard YouTubeConsent.granted else { throw BackingError.consentRequired }
        guard let url = YouTubeSearch.url(for: query) else { return }
        stop()
        searched = query.trimmingCharacters(in: .whitespacesAndNewlines)
        videoID = nil
        failure = nil
        answered = false
        loading = true
        deadline = Task { [weak self, limit] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            self?.reachLimit()
        }
        latest = load(web, URLRequest(url: url, timeoutInterval: 20))
    }

    func stop() {
        guard searched != nil else { return }
        deadline?.cancel()
        latest = nil
        web.pauseAllMediaPlayback(completionHandler: nil)
        web.stopLoading()
    }

    private func updateAddress() {
        canGoBack = web.canGoBack
        videoID = failure == nil ? YouTubeSearch.videoID(at: web.url) : nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == false { return .allow }
        guard let url = action.request.url, YouTubeSearch.allows(url) else { return .cancel }
        if action.targetFrame == nil {
            webView.load(action.request)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        started(navigation)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        appeared(navigation)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(navigation, error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(navigation, error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failed(latest, URLError(.networkConnectionLost))
    }

    func started(_ page: AnyObject?) {
        // A search that has ended stays ended until the musician searches again.
        guard failure == nil else { return }
        latest = page
        loading = true
        videoID = nil
    }

    func appeared(_ page: AnyObject?) {
        if page === latest { answered = true }
    }

    func finished(_ page: AnyObject?) {
        guard page === latest else { return }
        deadline?.cancel()
        loading = false
        updateAddress()
    }

    func failed(_ page: AnyObject?, _ error: Error) {
        guard page === latest, (error as? URLError)?.code != .cancelled else { return }
        end(localized("Check your internet connection and search again. You can also use an audio file on this device."))
    }

    private func reachLimit() {
        // YouTube is on screen already. Slow pictures are no reason to take it away.
        if answered { loading = false }
        else { end(localized("YouTube didn’t answer. Search again, or go back and use an audio file on this device.")) }
    }

    private func end(_ reason: String) {
        stop()
        loading = false
        videoID = nil
        failure = reason
    }
}

private struct SearchResults: UIViewRepresentable {
    let browser: SearchBrowser
    func makeUIView(context: Context) -> WKWebView { browser.web }
    func updateUIView(_ web: WKWebView, context: Context) {}
}

struct YouTubeSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var browser: SearchBrowser
    @State private var failure: String?
    @FocusState private var editing: Bool
    private let connect: (String, String) throws -> Void

    init(initialQuery: String, connect: @escaping (String, String) throws -> Void) {
        _browser = State(initialValue: SearchBrowser(query: initialQuery))
        self.connect = connect
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(localized("Song or artist"), text: $browser.query)
                        .focused($editing).submitLabel(.search).onSubmit(search)
                        .autocorrectionDisabled()
                        .accessibilityLabel(localized("YouTube search")).accessibilityIdentifier("videoQuery")
                    if !browser.query.isEmpty {
                        Button { browser.query = ""; editing = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(localized("Clear search text")).accessibilityIdentifier("clearVideoQuery")
                    }
                }
                .padding(.leading, 12).frame(minHeight: 44)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                Button(action: search) {
                    Text(localized("Search")).fontWeight(.semibold)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .disabled(YouTubeSearch.url(for: browser.query) == nil)
                .accessibilityIdentifier("submitVideoSearch")
            }.padding(.horizontal).padding(.vertical, 8)
            if browser.searched != nil {
                if let failure = browser.failure {
                    // With the largest text the button would otherwise end up below the screen.
                    ViewThatFits(in: .vertical) {
                        problem(failure)
                        ScrollView { problem(failure) }
                    }
                } else {
                    HStack(spacing: 10) {
                        Button { browser.web.goBack() } label: {
                            Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                        }.disabled(!browser.canGoBack).accessibilityLabel(localized("Previous search page"))
                        if browser.loading { ProgressView().controlSize(.small) }
                        if let id = browser.videoID {
                            Spacer()
                            Button { choose(id) } label: { Text(localized("Use this video")).frame(minHeight: 32) }
                                .buttonStyle(.borderedProminent).accessibilityIdentifier("connectSearchVideo")
                        } else {
                            Text(localized("Open a video to use it as a backing track."))
                                .font(.footnote).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                    }.padding(.horizontal, 12)
                    Divider()
                    SearchResults(browser: browser)
                }
            } else {
                ContentUnavailableView {
                    Label(localized("Find a backing track on YouTube"), systemImage: "play.rectangle")
                } description: {
                    Text(localized("Tap Search to send your query to YouTube. Open the video you want and tap “Use this video”."))
                }
            }
        }
        .navigationTitle(localized("YouTube search")).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(localized("Backing track"), systemImage: "chevron.left") { dismiss() }
                    .accessibilityIdentifier("closeVideoSearch")
            }
        }
        .onDisappear { browser.stop() }
        .onChange(of: phase) {
            if phase != .active, browser.searched != nil { browser.web.pauseAllMediaPlayback(completionHandler: nil) }
        }
        .alert(localized("Can’t open backing track"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(localized("OK"), role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func problem(_ reason: String) -> some View {
        ContentUnavailableView {
            Label(localized("Can’t open YouTube"), systemImage: "wifi.exclamationmark")
        } description: { Text(reason) } actions: {
            Button(action: search) { Text(localized("Search again")).frame(minHeight: 34) }
                .buttonStyle(.borderedProminent)
                .disabled(YouTubeSearch.url(for: browser.query) == nil)
                .accessibilityIdentifier("retryVideoSearch")
        }
    }

    private func search() {
        do {
            try browser.search()
            editing = false
        } catch { failure = error.localizedDescription }
    }

    private func choose(_ id: String) {
        guard id == YouTubeSearch.videoID(at: browser.web.url) else { return }
        browser.stop()
        do { try connect("https://www.youtube.com/watch?v=\(id)", browser.searched ?? "") }
        catch { failure = error.localizedDescription }
    }
}
