import SwiftUI
import UniformTypeIdentifiers

struct BackingPicker: View {
    let session: BackingSession
    let book: Repertoire
    let initialQuery: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var importing = false
    @State private var importTask: Task<Void, Never>?
    @State private var addingLink = false
    @State private var link = ""
    @State private var title = ""
    @State private var linkProblem = false
    @State private var rejections = 0
    @FocusState private var editing: LinkRow?
    private enum LinkRow: Hashable { case link, problem, name, add }
    /// Heights of the link rows, and of the part of the form that no bar or keyboard covers.
    @State private var heights: [LinkRow: CGFloat] = [:]
    @State private var room: CGFloat = 0
    @State private var failure: Failure?
    @State private var showingAll = false
    @State private var renaming: BackingTrack?
    @State private var newName = ""
    @State private var renameFailure: String?
    @State private var deleting: BackingTrack?
    @State private var method: RecordingMethod = .screen
    @State private var path: [Route] = []
    private enum Route: Hashable { case notice, search, copy }
    @State private var previousTake: BackingTrack?
    @State private var pendingVideo: VideoRequest?

    private enum VideoRequest {
        case search
        case link(String, String)
        case saved(BackingTrack)
    }

    /// Keep the primary source choices near the top even with many saved tracks.
    private let quickCount = 3

    private struct Failure {
        let title: String
        let message: String
    }

    /// Nothing can be added while a saved file is unreadable.
    private var locked: Bool { session.loadFailed || session.timingLoadFailed }

    var body: some View {
        NavigationStack(path: $path) {
            scrollingChoices
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .copy:
                    PracticeCopyView(book: book, title: previousTake?.name ?? session.score.title,
                                     timing: previousTake.flatMap { ScoreTiming.imported($0, for: session.score) } ??
                                        (session.savedScoreTrack?.matches(session.score) == true && session.hasScoreTiming ? session.scoreTiming : nil),
                                     rate: session.rate) { dismiss() }
                case .notice:
                    RightsNotice {
                        guard let request = pendingVideo else { path = []; return }
                        pendingVideo = nil
                        openVideo(request)
                    }
                    .navigationBarBackButtonHidden()
                case .search:
                    YouTubeSearchView(initialQuery: initialQuery) { link, name in
                        try session.connectSearchResult(link, name: name, method: method)
                        dismiss()
                    }
                }
            }
            .navigationTitle(localized("Page turns & practice"))
            .navigationBarTitleDisplayMode(.inline)
            .persistentSheetActions()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(localized("Close")) { dismiss() }.disabled(session.loading) }
            }
            .disabled(session.loading)
            .overlay {
                if session.loading {
                    VStack(spacing: 14) {
                        ProgressView(localized("Checking audio"))
                        Button { importTask?.cancel() } label: {
                            Text(localized("Cancel")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                    }.padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .interactiveDismissDisabled(session.loading)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                importTask = Task {
                    do { try await session.addAudio(result.get(), method: method); dismiss() }
                    catch is CancellationError { return }
                    catch { fail(localized("Can’t open backing track"), error) }
                }
            }
            .alert(localized("Rename backing track"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { track in
                TextField(localized("Track name"), text: $newName)
                Button(localized("Cancel"), role: .cancel) {}
                Button(localized("Save")) { rename(track) }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: { _ in
                Text(renameFailure ?? localized("Your timing and playing order will stay the same."))
            }
            .alert(localized("Delete this backing track?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { track in
                Button(localized("Delete backing track"), role: .destructive) { delete(track) }
                    .accessibilityIdentifier("confirmDeleteBacking")
                Button(localized("Cancel"), role: .cancel) {}
            } message: { track in Text(deletionWarning(track)) }
        }
        .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
               presenting: failure) { _ in
            Button(localized("OK"), role: .cancel) {}
        } message: { Text($0.message) }
        .onDisappear { importTask?.cancel() }
    }

    private var scrollingChoices: some View {
        ScrollViewReader { proxy in
            choices
                .background {
                    Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
                }
                .onChange(of: editing) { reveal(in: proxy) }
                .onChange(of: rejections) { reveal(in: proxy) }
                .onChange(of: editedHeight) { reveal(in: proxy) }
                .onChange(of: room) { reveal(in: proxy) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    reveal(in: proxy)
                }
        }
    }

    /// Other rows are measured as they scroll into view. Following those too would undo the scrolling.
    private var editedHeight: CGFloat? { editing.flatMap { heights[$0] } }

    private var choices: some View {
        Form {
            scoreOptions
            if locked {
                Section {
                    Text(session.timingLoadFailed ? ScoreTimingError.unreadable.localizedDescription :
                         localized("Couldn’t load your backing tracks. Page turns are saved separately with the score."))
                    Button(localized("Reload")) { session.retryLoadingTracks() }
                        .accessibilityIdentifier("reloadBackings")
                }
            }
            if let active = session.active, !active.scoreOnly {
                Section(localized("Current backing track")) {
                    row(active)
                    Button(localized("Turn off backing track"), systemImage: "speaker.slash") {
                        session.stopReference()
                        dismiss()
                    }.accessibilityIdentifier("disconnect")
                }
            }
            if session.hasScoreTiming { saved }
            sources
            if !session.hasScoreTiming { saved }
            if let active = session.active { timing(active) }
            Section {
                NavigationLink(localized("Copyright & Privacy")) { RightsNotice() }
                    .accessibilityIdentifier("backingRights")
            } footer: {
                Text(localized("Only import files you have the right to use. Segno doesn’t send your scores or audio files to the developer."))
            }
        }
    }

    private var sources: some View {
        Section {
            Button { requestVideo(.search) } label: {
                sourceLabel(localized("Search YouTube"), symbol: "play.rectangle.fill")
                    .fontWeight(.semibold).frame(minHeight: 32)
            }
            .accessibilityIdentifier("videoSearch")
            Button { importing = true } label: {
                sourceLabel(localized("Import audio file"), symbol: "waveform.badge.plus")
            }
            .accessibilityIdentifier("importAudio")
            Button { addingLink.toggle() } label: {
                sourceLabel(localized("Use a link"), symbol: "link", trailing: addingLink ? "chevron.up" : "chevron.down")
            }
            .accessibilityIdentifier("videoLinkOptions")
            if addingLink { linkRows }
        } header: { Text(localized("Optional backing tracks")) } footer: {
            Text(locked ? localized("Reload first, then you can add a backing track.") :
                 localized("YouTube plays with the video on screen. For audio only, choose a file on your device."))
        }
        .disabled(locked)
    }

    private func sourceLabel(_ title: String, symbol: String, trailing: String? = nil) -> some View {
        // A disabled row keeps its symbol in the accent color by itself.
        let style = locked ? AnyShapeStyle(Color.primary.opacity(0.65)) : AnyShapeStyle(.tint)
        return HStack {
            Label { Text(title).foregroundStyle(style) } icon: { Image(systemName: symbol).foregroundStyle(style) }
            if let mark = locked ? "lock.fill" : trailing {
                Spacer()
                Image(systemName: mark).font(.caption).foregroundStyle(style).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var linkRows: some View {
        measured(.link, entry(localized("YouTube video link"), example: "https://youtu.be/…", text: $link, row: .link,
                              clear: localized("Clear video link")))
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .onChange(of: link) {
                if link.isEmpty || BackingTrack.youtubeID(link) != nil { linkProblem = false }
            }
            .listRowSeparator(linkProblem ? .hidden : .automatic, edges: .bottom)
        if linkProblem {
            measured(.problem, Label { Text(linkAdvice) } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            })
            .font(.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("videoLinkProblem")
        }
        measured(.name, entry(localized("Track name (optional)"), example: localized("Song or artist"), text: $title, row: .name,
                              clear: localized("Clear track name")))
        measured(.add, Button(action: addLink) {
            Text(localized("Add video")).frame(maxWidth: .infinity, minHeight: 32)
        })
        .buttonStyle(.borderedProminent).tint(Color.segnoFill)
        .disabled(link.isEmpty)
        .accessibilityIdentifier("addVideo")
    }

    private var linkAdvice: String { localized("Paste a YouTube video link, such as https://youtu.be/…") }

    private func measured(_ row: LinkRow, _ content: some View) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[row] = $0 }.id(row)
    }

    private func entry(_ name: String, example: String, text: Binding<String>, row: LinkRow, clear: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The field already says its name aloud.
            Text(name).font(.subheadline).accessibilityHidden(true)
            HStack(spacing: 8) {
                TextField(name, text: text, prompt: Text(verbatim: example))
                    .focused($editing, equals: row)
                    .submitLabel(.go).onSubmit(addLink)
                    .accessibilityLabel(name)
                    .accessibilityIdentifier(row == .link ? "videoLink" : "videoName")
                if !text.wrappedValue.isEmpty {
                    Button {
                        text.wrappedValue = ""
                        editing = row
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(clear)
                    .accessibilityIdentifier(row == .link ? "clearVideoLink" : "clearVideoName")
                }
            }
            .frame(minHeight: 44)
        }
    }

    /// Shows the whole link form above the keyboard. Without room for all of it, the field being typed in comes first.
    private func reveal(in proxy: ScrollViewProxy) {
        guard let editing else { return }
        func fits(_ rows: [LinkRow]) -> Bool {
            var total: CGFloat = 0
            for row in rows {
                guard let height = heights[row] else { return false }
                total += height + 32 // The list keeps a margin above and below each row.
            }
            return total <= room
        }
        let form: [LinkRow] = linkProblem ? [.link, .problem, .name, .add] : [.link, .name, .add]
        let target: LinkRow = fits(form) ? .link : editing
        // The field is at the bottom of its row, under its name.
        proxy.scrollTo(target, anchor: fits([target]) ? .top : .bottom)
    }

    private func addLink() {
        guard BackingTrack.youtubeID(link) != nil else {
            linkProblem = true
            editing = .link
            rejections += 1
            // The focus may already be in the field, and then nothing else would be read.
            var advice = AttributedString(linkAdvice)
            advice.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(advice).post()
            return
        }
        requestVideo(.link(link, title))
    }

    @ViewBuilder private var scoreOptions: some View {
        let saved = session.hasScoreTiming
        let stale = session.savedScoreTrack?.matches(session.score) == false
        if !saved && !stale && !session.timingLoadFailed && session.canChooseLines {
            RecordingMethodSection(method: $method)
        }
        Section {
            if stale {
                Text(localized("The line order changed. Your timing is safe. Restore the previous order or mark new turns on a copy."))
                    .foregroundStyle(.secondary)
            } else if !session.timingLoadFailed {
                Button {
                    do {
                        if !session.scoreOnly || !session.followingSaved || !saved {
                            try session.useScoreClock(method: method, keepPosition: saved)
                        }
                        dismiss()
                    } catch { fail(localized("Can’t change timing"), error) }
                } label: {
                    HStack {
                        Image(systemName: saved ? "music.note" : "timer")
                        Text(saved ? localized("Use score only") : localized("Mark turns without audio"))
                            .minimumScaleFactor(0.82)
                        Spacer(minLength: 6)
                        if saved, !session.isTab, let track = session.savedScoreTrack {
                            Text(track.recordingMethod.title).font(.subheadline)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
                }
                .accessibilityIdentifier("useScore")
                .buttonStyle(.borderedProminent).tint(Color.segnoFill)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }
            if saved && !stale && !session.isTab {
                Button(localized("Resume marking"), systemImage: "pencil.line") {
                    do {
                        if session.active == nil { try session.useScoreClock() }
                        session.resumeMarking()
                        dismiss()
                    } catch { fail(localized("Can’t change timing"), error) }
                }.accessibilityIdentifier("resumeMarking")
            }
            if !session.isTab, saved || stale || session.timingLoadFailed || session.active != nil {
                Button(localized("Create a practice copy"), systemImage: "doc.on.doc") {
                    previousTake = nil
                    path.append(.copy)
                }.accessibilityIdentifier("practiceCopy")
            }
            if session.scoreOnly, !session.isTab {
                Button(localized("Hide page turn controls"), systemImage: "eye.slash") {
                    session.disconnect()
                    dismiss()
                }.accessibilityIdentifier("disconnect")
            }
        } footer: {
            if session.isTab {
                Text(localized("Segno follows the beats in the file. To play with a recording, choose audio or a video below and tap once on a first beat."))
            } else if saved && !stale {
                Text(localized("Next time, open the score and tap Play to follow your marks. Make a copy to practice at a slower pace."))
            } else if !stale && !session.timingLoadFailed {
                Text(localized("You can mark turns without video or audio. The timing is saved with this score."))
            }
        }
    }

    /// The last pick comes first, labeled; it is never connected until tapped.
    @ViewBuilder private var saved: some View {
        let others = session.orderedTracks.filter { $0.id != session.active?.id }
        if !others.isEmpty {
            let folded = !showingAll && others.count > quickCount + 1
            Section {
                ForEach(folded ? Array(others.prefix(quickCount)) : others) { row($0) }
                if others.count > quickCount + 1 {
                    Button(showingAll ? localized("Show less") : localized("Show %1$@ more", others.count - quickCount),
                           systemImage: showingAll ? "chevron.up" : "chevron.down") { showingAll.toggle() }
                        .accessibilityIdentifier("allBackings")
                }
            } header: { Text(localized("Saved backing tracks")) } footer: {
                if session.timingLoadFailed { Text(localized("Reload your page turns first, then you can choose a backing track.")) }
                else { Text(session.isTab ? localized("Each recording keeps its own matched bars.") : localized("Choosing another track won’t change the score’s page turns.")) }
            }
        }
    }

    private func row(_ track: BackingTrack) -> some View {
        let selected = session.active?.id == track.id
        let tracks = session.orderedTracks
        let lastUsed = !selected && session.lastTrackID == track.id
        let details = (lastUsed ? [localized("Last used")] : []) + [track.kindAndLength]
        let spoken: [String] = [track.name, details.joined(separator: " · "), track.place(among: tracks)].compactMap { $0 }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8)) :
            AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button { choose(track) } label: {
                trackLabel(track, details: details.joined(separator: " · "), selected: selected)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(session.timingLoadFailed)
            .accessibilityLabel(spoken.joined(separator: ", "))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("backing.\(track.id.uuidString)")
            .contextMenu { actions(track) }
            Menu { actions(track) } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(localized("More options for %1$@", track.spokenName(among: tracks)))
            .accessibilityIdentifier("backingMore.\(track.id.uuidString)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // No destructive role here: it collapses the row before the confirmation is answered.
            Button(localized("Delete"), systemImage: "trash") { deleting = track }
                .tint(.red)
                .accessibilityIdentifier("removeBacking")
        }
    }

    @ViewBuilder private func trackLabel(_ track: BackingTrack, details: String, selected: Bool) -> some View {
        let large = typeSize.isAccessibilitySize
        let name = Text(track.name).font(.headline).foregroundStyle(.primary)
            .lineLimit(large ? 4 : 2).truncationMode(.middle).multilineTextAlignment(.leading)
        let note = Text(details).font(.subheadline).foregroundStyle(.secondary)
        let symbol = Image(systemName: track.videoID == nil ? "waveform" : "play.rectangle")
            .font(.title2).foregroundStyle(.tint)
        let check = Image(systemName: "checkmark").font(.headline).foregroundStyle(.tint)
        if large {
            // Beside the symbol and the menu, even a short name breaks inside a word.
            VStack(alignment: .leading, spacing: 4) {
                name
                HStack(spacing: 12) {
                    symbol
                    note
                    Spacer(minLength: 0)
                    if selected { check }
                }
            }
        } else {
            HStack(spacing: 12) {
                symbol.frame(width: 28)
                VStack(alignment: .leading, spacing: 4) { name; note }
                Spacer(minLength: 0)
                if selected { check }
            }
        }
    }

    @ViewBuilder private func actions(_ track: BackingTrack) -> some View {
        if let archived = session.tracks.first(where: { $0.id == track.id }),
           ScoreTiming.imported(archived, for: session.score) != nil {
            Button(localized("Make a copy with earlier timing"), systemImage: "doc.on.doc") {
                previousTake = archived
                path.append(.copy)
            }.accessibilityIdentifier("archivedTake")
        }
        Button(localized("Rename"), systemImage: "pencil") {
            newName = track.name
            renameFailure = nil
            renaming = track
        }.accessibilityIdentifier("renameBacking")
        Divider()
        Button(localized("Delete"), systemImage: "trash", role: .destructive) { deleting = track }
            .accessibilityIdentifier("deleteBacking")
    }

    @ViewBuilder private func timing(_ active: BackingTrack) -> some View {
        let setup = active.videoID != nil && session.video == nil
        if setup || !active.cues.isEmpty {
            Section(localized("Turn timing")) {
                if setup {
                    Button(localized("Reopen YouTube video"), systemImage: "play.rectangle") {
                        requestVideo(.saved(active))
                    }.accessibilityIdentifier("pickerVideoSetup")
                }
                if session.usesLegacyTiming {
                    Button(localized("Keep earlier marks and start timing by line"), systemImage: "rectangle.split.3x1") {
                        do { try session.startResponsiveTiming(); dismiss() }
                        catch { fail(localized("Can’t change timing"), error) }
                    }.accessibilityIdentifier("startResponsiveTiming")
                } else if !active.cues.isEmpty {
                    Button(localized("Use previous layout and timing"), systemImage: "arrow.uturn.backward") {
                        do { try session.useLegacyTiming(); dismiss() }
                        catch { fail(localized("Can’t change timing"), error) }
                    }.accessibilityIdentifier("useLegacyTiming")
                }
            }
        }
    }

    private func deletionWarning(_ track: BackingTrack) -> String {
        let reference = session.tracks.first { $0.id == track.id }
        var lines = [track.name, localized("Page turns saved with the score will stay intact.")]
        if reference?.hasRecordedTiming == true {
            lines.append(localized("Earlier marks stored only with this track will also be deleted. Make a copy first if you need them."))
        }
        if track.videoID == nil { lines.append(localized("The app’s local copy of the audio file will also be deleted.")) }
        return lines.joined(separator: "\n")
    }

    private func choose(_ track: BackingTrack) {
        if track.videoID != nil { requestVideo(.saved(track)); return }
        do {
            try session.selectForPlayback(track, method: method)
            dismiss()
        } catch { fail(localized("Can’t open backing track"), error) }
    }

    private func requestVideo(_ request: VideoRequest) {
        if YouTubeConsent.granted { openVideo(request) }
        else { pendingVideo = request; path = [.notice] }
    }

    private func openVideo(_ request: VideoRequest) {
        do {
            switch request {
            case .search: path = [.search]; return
            case .link(let url, let title): try session.addVideo(url, title: title, method: method)
            case .saved(let track): try session.selectForPlayback(track, method: method)
            }
            dismiss()
        } catch { fail(localized("Can’t open backing track"), error) }
    }

    private func rename(_ track: BackingTrack) {
        let name = newName
        // Runs after the alert closes, so a failure can reopen it with the reason.
        Task {
            do { try session.rename(track, to: name) }
            catch {
                renameFailure = error.localizedDescription
                renaming = track
            }
        }
    }

    private func delete(_ track: BackingTrack) {
        // Runs after the dialog closes, so a failure alert can follow it.
        Task {
            do { try session.remove(track) }
            catch { fail(localized("Can’t delete backing track"), error) }
        }
    }

    private func fail(_ title: String, _ error: any Error) {
        // Closing the sheet mid-import cancels the copy; that is not a failure to report.
        if error is CancellationError || (error as? CocoaError)?.code == .userCancelled { return }
        failure = Failure(title: title, message: error.localizedDescription)
    }
}

extension BackingTrack {
    var kindAndLength: String {
        let kind = videoID == nil ? localized("Audio file") : "YouTube"
        return mediaDuration.map { kind + " · " + $0.shortClock } ?? kind
    }

    /// Tells apart tracks whose name, kind and length are all the same.
    func place(among tracks: [BackingTrack]) -> String? {
        let alike = tracks.filter { $0.name == name && $0.kindAndLength == kindAndLength }
        guard alike.count > 1, let index = alike.firstIndex(where: { $0.id == id }) else { return nil }
        return localized("No. %1$@", index + 1)
    }

    /// The name alone, unless another track has it too.
    func spokenName(among tracks: [BackingTrack]) -> String {
        guard tracks.contains(where: { $0.id != id && $0.name == name }) else { return name }
        return [name, kindAndLength, place(among: tracks)].compactMap { $0 }.joined(separator: ", ")
    }
}
