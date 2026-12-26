import SwiftUI
import UniformTypeIdentifiers

struct BackingPicker: View {
    let session: BackingSession
    let book: Repertoire
    let initialQuery: String
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var importTask: Task<Void, Never>?
    @State private var addingLink = false
    @State private var link = ""
    @State private var title = ""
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

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                scoreOptions
                if session.loadFailed || session.timingLoadFailed {
                    Section {
                        Text(session.timingLoadFailed ? ScoreTimingError.unreadable.localizedDescription :
                             localized("Couldn’t load your backing tracks. Page turns are saved separately with the score."))
                        Button(localized("Reload")) { session.retryLoadingTracks() }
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
                Section {
                    Button { requestVideo(.search) } label: {
                        Label(localized("Search YouTube"), systemImage: "play.rectangle.fill")
                            .fontWeight(.semibold).frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("videoSearch")
                    Button(localized("Import audio file"), systemImage: "waveform.badge.plus") { importing = true }
                        .accessibilityIdentifier("importAudio")
                    Button {
                        addingLink.toggle()
                    } label: {
                        HStack {
                            Label(localized("Use a link"), systemImage: "link")
                            Spacer()
                            Image(systemName: addingLink ? "chevron.up" : "chevron.down").font(.caption)
                        }
                    }
                    .accessibilityIdentifier("videoLinkOptions")
                    if addingLink {
                        HStack(spacing: 8) {
                            TextField(localized("Paste video link"), text: $link)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit { if !link.isEmpty { requestVideo(.link(link, title)) } }
                                .accessibilityIdentifier("videoLink")
                            Button(localized("Add video")) { requestVideo(.link(link, title)) }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.segnoFill).fixedSize()
                                .disabled(link.isEmpty).accessibilityIdentifier("addVideo")
                        }
                        TextField(localized("Track name (optional)"), text: $title)
                            .submitLabel(.go)
                            .onSubmit { if !link.isEmpty { requestVideo(.link(link, title)) } }
                    }
                } header: { Text(localized("Optional backing tracks")) } footer: {
                    Text(localized("YouTube plays with the video on screen. For audio only, choose a file on your device."))
                }
                .disabled(session.loadFailed || session.timingLoadFailed)
                if !session.hasScoreTiming { saved }
                if let active = session.active { timing(active) }
                Section {
                    NavigationLink(localized("Copyright & Privacy")) { RightsNotice() }
                        .accessibilityIdentifier("backingRights")
                } footer: {
                    Text(localized("Only import files you have the right to use. Segno doesn’t send your scores or audio files to the developer."))
                }
            }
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
                        Button(localized("Cancel")) { importTask?.cancel() }.frame(minHeight: 44)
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
                Text(session.isTab ? localized("Each recording keeps its own matched bars.") : localized("Choosing another track won’t change the score’s page turns."))
            }
        }
    }

    private func row(_ track: BackingTrack) -> some View {
        let selected = session.active?.id == track.id
        var parts = [track.videoID == nil ? localized("Audio") : "YouTube"]
        if let length = track.mediaDuration { parts.append(length.shortClock) }
        if !selected && session.lastTrackID == track.id { parts.insert(localized("Last used"), at: 0) }
        let details = parts.joined(separator: " · ")
        return HStack(spacing: 0) {
            Button { choose(track) } label: {
                HStack(spacing: 12) {
                    Image(systemName: track.videoID == nil ? "waveform" : "play.rectangle")
                        .font(.title2).foregroundStyle(.tint).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.name).font(.headline).foregroundStyle(.primary).lineLimit(2)
                        Text(details).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark").font(.headline).foregroundStyle(.tint) }
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.name), \(details)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("backing.\(track.id.uuidString)")
            .contextMenu { actions(track) }
            Menu { actions(track) } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(localized("More backing track options"))
            .accessibilityIdentifier("backingMore.\(track.id.uuidString)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // No destructive role here: it collapses the row before the confirmation is answered.
            Button(localized("Delete"), systemImage: "trash") { deleting = track }
                .tint(.red)
                .accessibilityIdentifier("removeBacking")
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
