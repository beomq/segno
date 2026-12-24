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
private final class SearchBrowser: NSObject, WKNavigationDelegate {
    let web: WKWebView
    private(set) var loading = false
    private(set) var videoID: String?
    private(set) var canGoBack = false
    private(set) var failure: String?
    private(set) var query = ""
    @ObservationIgnored private var address: NSKeyValueObservation?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        // YouTube also navigates within the current document, without didFinish.
        address = web.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateAddress() }
        }
    }

    func search(_ text: String) {
        guard let url = YouTubeSearch.url(for: text) else { return }
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        videoID = nil
        failure = nil
        loading = true
        web.pauseAllMediaPlayback(completionHandler: nil)
        web.load(URLRequest(url: url, timeoutInterval: 20))
    }

    func stop() {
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
        loading = true
        failure = nil
        videoID = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        updateAddress()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failed(URLError(.networkConnectionLost))
    }

    private func failed(_ error: Error) {
        guard (error as? URLError)?.code != .cancelled else { return }
        loading = false
        videoID = nil
        failure = localized("Check your internet connection and search again. You can also use an audio file on this device.")
        stop()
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
    @State private var query: String
    @State private var browser: SearchBrowser?
    @State private var failure: String?
    @FocusState private var editing: Bool
    private let connect: (String, String) throws -> Void

    init(initialQuery: String, connect: @escaping (String, String) throws -> Void) {
        _query = State(initialValue: initialQuery)
        self.connect = connect
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(localized("Song or artist"), text: $query)
                        .focused($editing).submitLabel(.search).onSubmit(search)
                        .autocorrectionDisabled().accessibilityIdentifier("videoQuery")
                    if !query.isEmpty {
                        Button { query = ""; editing = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.accessibilityLabel(localized("Clear search text"))
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                Button(localized("Search"), action: search)
                    .fontWeight(.semibold).frame(minHeight: 44)
                    .disabled(YouTubeSearch.url(for: query) == nil)
                    .accessibilityIdentifier("submitVideoSearch")
            }.padding(.horizontal).padding(.vertical, 8)
            if let browser {
                if let failure = browser.failure {
                    ContentUnavailableView {
                        Label(localized("Can’t open YouTube"), systemImage: "wifi.exclamationmark")
                    } description: { Text(failure) } actions: {
                        Button(localized("Search again")) { browser.search(browser.query) }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("retryVideoSearch")
                    }
                } else {
                    HStack(spacing: 10) {
                        Button { browser.web.goBack() } label: {
                            Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                        }.disabled(!browser.canGoBack).accessibilityLabel(localized("Previous search page"))
                        if browser.loading { ProgressView().controlSize(.small) }
                        if let id = browser.videoID {
                            Spacer()
                            Button(localized("Use this video")) { choose(id, in: browser) }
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
        .onDisappear { browser?.stop() }
        .onChange(of: phase) {
            if phase != .active { browser?.web.pauseAllMediaPlayback(completionHandler: nil) }
        }
        .alert(localized("Can’t open backing track"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(localized("OK"), role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func search() {
        guard YouTubeConsent.granted else {
            failure = localized("Review the YouTube notice under Page turns & practice.")
            return
        }
        guard YouTubeSearch.url(for: query) != nil else { return }
        editing = false
        let page = browser ?? SearchBrowser()
        browser = page
        page.search(query)
    }

    private func choose(_ id: String, in browser: SearchBrowser) {
        guard id == YouTubeSearch.videoID(at: browser.web.url) else { return }
        browser.stop()
        do { try connect("https://www.youtube.com/watch?v=\(id)", browser.query) }
        catch { failure = error.localizedDescription }
    }
}
