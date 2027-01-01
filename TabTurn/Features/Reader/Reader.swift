import SwiftUI
import UniformTypeIdentifiers

struct Reader: View {
    @Environment(\.sideToolbarEdge) private var sideToolbarEdge
    @State private var book: Repertoire
    @State private var showingSettings = false
    @State private var nextSetting: RemoteSettings.Destination?
    @AppStorage("keepScoreAwake") private var keepAwake = false
    @AppStorage("paperTone") private var paperTone = PaperTone.light
    @AppStorage(YouTubeConsent.key) private var youTubeAllowed = false
    @Environment(\.colorScheme) private var scheme
    @State private var choosingBacking = false
    @State private var showingTiming = false
    @State private var showingCopy = false
    @State private var full = false
    @State private var savedDisplay: ScoreDisplay?
    @State private var savedPosition = 0
    @State private var savedPart: TabPart?
    @State private var measuredSize = CGSize.zero
    @State private var hint = false
    @AppStorage("fullScreenHintSeen") private var hintSeen = false
    @State private var bindings = RemoteBindings()
    @StateObject private var volume = VolumeInput()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    private let previewing: Bool
    private let launching: Bool

    init(book: Repertoire = Repertoire(), launching: Bool = false) {
        previewing = false
        self.launching = launching
        _book = State(initialValue: book)
    }

    init(preview draft: ArrangementDraft) {
        previewing = true
        launching = false
        let book = Repertoire()
        book.open(draft.edited, preview: true)
        if draft.edited.rowSlices != nil { book.display.fixed = false }
        book.position = draft.selectedIndex ?? 0
        _book = State(initialValue: book)
    }

    private var listenToVolume: Bool {
        !previewing && available && book.document != nil &&
        bindings.acceptsVolume(videoOpen: book.backing?.video != nil)
    }

    private var available: Bool {
        phase == .active && book.isReading && !showingSettings && !choosingBacking && !showingTiming && !showingCopy
    }

    private var preventSleep: Bool {
        phase == .active && book.document != nil && book.editor == nil &&
            (keepAwake || book.backing?.playing == true)
    }

    var body: some View {
        GeometryReader { proxy in
            if launching || book.editor != nil {
                Color(uiColor: .systemBackground)
            } else if book.document != nil {
                let size = book.useRows && measuredSize != .zero ? measuredSize : proxy.size
                let layout = book.layout(for: size)
                if #available(iOS 27.1, *), ownsSideBar(proxy.safeAreaInsets) {
                    NavigationStack {
                        reader(layout, size: size, window: proxy.size, side: true)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { if !full { sideTools } }
                            .toolbarVerticalCompressionBehavior(.prefersToolbarItems)
                            .toolbar(full ? .hidden : .visible, for: .navigationBar)
                    }
                } else {
                    reader(layout, size: size, window: proxy.size, side: false)
                }
            } else {
                MyScores(book: book, showingSettings: $showingSettings, side: ownsSideBar(proxy.safeAreaInsets))
            }
        }
        .task {
            guard !previewing else { return }
            await book.loadScores()
            book.sync.request(book, refresh: true)
            #if DEBUG && targetEnvironment(simulator)
            if let path = ProcessInfo.processInfo.environment["TABTURN_TEST_OPEN_PDF"] {
                book.add(URL(filePath: path))
            }
            #endif
        }
        .modifier(TurnSyncEvents(book: book, preview: previewing,
                                 editing: choosingBacking || showingTiming || showingCopy || savedDisplay != nil))
        .statusBarHidden(full)
        .onChange(of: book.selection?.id) {
            full = false
            savedDisplay = nil
        }
        .onChange(of: book.backing?.hasScoreTiming) { _, saved in
            if saved != nil { Task { await book.refreshBackingLabel() } }
        }
        .onChange(of: book.backing?.video != nil) {
            if book.backing?.video != nil { full = false; savedDisplay = nil }
        }
        .onChange(of: youTubeAllowed) {
            if !youTubeAllowed, book.backing?.active?.videoID != nil { book.backing?.stopReference() }
        }
        .task(id: book.backing?.audioIdentity) { await book.backing?.observeAudio() }
        .onOpenURL { url in
            guard !previewing else { return }
            choosingBacking = false
            showingTiming = false
            showingCopy = false
            showingSettings = false
            book.receive(url)
        }
        .onChange(of: book.canTakeFile) { book.takeNextFile() }
        .fileImporter(isPresented: $book.choosingFile, allowedContentTypes: [.pdf] + TabFile.extensions.compactMap { UTType(filenameExtension: $0) }) { result in
            switch result {
            case .success(let url): book.add(url)
            case .failure(let error): book.error = error.localizedDescription
            }
        }
        .confirmationDialog(localized("Which part do you play?"), isPresented: $book.choosingPart, titleVisibility: .visible) {
            if let tune = book.tune {
                ForEach(tune.tracks.indices.filter { tune.tracks[$0].isPlayable }, id: \.self) { track in
                    Button(tune.partName(track)) { book.play(TabPart(track: track, words: tune.singer(for: track))) }
                }
            }
        } message: { Text(localized("You can change it later in Layout.")) }
        .alert(removalTitle, isPresented: Binding(
            get: { !book.pendingRemoval.isEmpty },
            set: { if !$0 { book.pendingRemoval = [] } }
        ), presenting: book.pendingRemoval) { scores in
            Button(localized("Delete"), role: .destructive) { Task { await book.remove(scores) } }
                .accessibilityIdentifier("confirmDelete")
            Button(localized("Cancel"), role: .cancel) {}
        } message: { scores in
            Text(removalMessage(scores))
        }
        .disabled(book.loading)
        .overlay {
            if let operation = book.operation { ProgressView(operation).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) }
        }
        .fullScreenCover(item: $book.editor) { score in
            ScoreEditor(score: score, onSave: book.save)
        }
        .alert(localized("Can’t process score"), isPresented: Binding(
            get: { book.error != nil }, set: { if !$0 { book.error = nil } }
        )) {
            Button(localized("OK"), role: .cancel) {}
        } message: { Text(book.error ?? "") }
        .background(Color(uiColor: .systemBackground))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: available) { _, active in
            if !active { book.backing?.pause() }
        }
        .onChange(of: preventSleep, initial: true) { _, keep in UIApplication.shared.isIdleTimerDisabled = keep }
        .onChange(of: listenToVolume, initial: true) { _, enabled in volume.listen(enabled) }
        .onDisappear {
            book.backing?.pause()
            UIApplication.shared.isIdleTimerDisabled = false
            volume.listen(false)
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            switch nextSetting {
            case .layout: openPanel()
            case .backing: choosingBacking = true
            case .timing: showingTiming = true
            case nil: break
            }
            nextSetting = nil
        }) {
            RemoteSettings(bindings: bindings, book: book) { destination in
                nextSetting = destination
                showingSettings = false
            }
        }
        .fullScreenCover(isPresented: $choosingBacking, onDismiss: {
            Task { await book.refreshBackingLabel() }
        }) {
            if let session = book.backing {
                BackingPicker(session: session, book: book, initialQuery: book.selection?.title ?? "")
            }
        }
        .sheet(isPresented: $showingCopy) {
            if let session = book.backing {
                NavigationStack {
                    PracticeCopyView(book: book, title: session.score.title, timing: session.scoreTiming, rate: session.rate) {
                        showingCopy = false
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(localized("Cancel")) { showingCopy = false }.disabled(book.loading)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingTiming) {
            if let session = book.backing, let track = session.active {
                TimingEditor(session: session, track: track)
            }
        }
        .alert(localized("Page turns and practice"), isPresented: Binding(get: { book.backing?.message != nil && !choosingBacking },
                                             set: { if !$0 { book.backing?.message = nil } })) {
            Button(localized("OK"), role: .cancel) {}
        } message: { Text(book.backing?.message ?? "") }
        // Dark paper between light bars would glare more than white paper does.
        .preferredColorScheme(paperTone == .dark && book.document != nil && book.editor == nil ? .dark : nil)
    }

    // The scene can report a toolbar edge when its host has already removed the
    // system strip. Use the strip only while this window still reserves it.
    private func ownsSideBar(_ insets: EdgeInsets) -> Bool {
        guard let edge = sideToolbarEdge else { return false }
        return edge == .trailing ? insets.trailing > 0 : insets.leading > 0
    }

    private var removalTitle: String {
        if book.pendingRemoval.count == 1, let score = book.pendingRemoval.first {
            return localized("Delete “%1$@”?", score.title)
        }
        return localized("Delete selected scores (%1$@)?", book.pendingRemoval.count)
    }

    private func removalMessage(_ scores: [SavedScore]) -> String {
        let warning = localized("This deletes the edits, backing tracks and marks on this device. The original in Files and any iCloud marks are kept.")
        guard scores.count > 1 else { return warning }
        let names = scores.prefix(3).map(\.title).joined(separator: ", ")
        return names + (scores.count > 3 ? localized(" and %1$@ more", scores.count - 3) : "") + "\n\n" + warning
    }

    /// A one-time hint within the reader. Keep the page and playback controls
    /// available, and never show it over the notation or in a performance.
    private var importTip: some View {
        notice(localized("Auto-detected lines and repeats can be inaccurate."), closeID: "dismissImportTip") { book.showImportTip = false } action: {
            Button { book.editCurrent() } label: {
                Text(localized("Edit")).font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(localized("Edit playing order"))
            .accessibilityIdentifier("reviewImport")
        }
        .onAppear { UserDefaults.standard.set(true, forKey: "scanNoticeSeen") }
    }

    private func notice(_ text: String, closeID: String, close: @escaping () -> Void,
                        @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            action()
            Button(action: close) {
                Image(systemName: "xmark").font(.subheadline.bold())
                    .foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel(localized("Close"))
            .accessibilityIdentifier(closeID)
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.08))
    }

    private func openPanel() {
        hint = false
        savedDisplay = book.display
        savedPosition = book.position
        savedPart = book.selection?.tab
    }

    private func closePanel(_ commit: Bool) {
        if commit {
            if !previewing { book.storeDisplay() }
        } else if let savedDisplay {
            book.display = savedDisplay
            book.position = savedPosition
            if let savedPart { book.play(savedPart) }
        }
        savedDisplay = nil
    }

    private func exitFull() {
        closePanel(false)
        full = false
        hint = false
    }

    private func reader(_ layout: ReadingLayout, size: CGSize, window: CGSize, side: Bool) -> some View {
        let compact = !side && (window.width >= 660 || (window.height < 480 && window.width >= 560))
        let pages = layout.pages
        let index = layout.index
        let current = layout.current
        let turn: (Int) -> Void = { book.turn($0, size: size) }
        let controls = HStack(spacing: 8) {
            turnButton(-1, disabled: index == 0, action: turn)
            if (!previewing || side) && book.backing?.video == nil { rewindButton }
            VStack(spacing: 3) {
                Text(current.label)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityIdentifier(book.selection.map { "score.\($0.id.uuidString)" } ?? "bars")
                Text(localized("%1$@ / %2$@", index + 1, pages.count))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.secondary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            turnButton(1, disabled: index == pages.count - 1, action: turn)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 4 : 10)
        .frame(maxWidth: 680)
        let stack = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let splitVideo = window.width >= 600 && window.width > window.height
        let content = splitVideo ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            if !full && !side {
                stack {
                    header
                    if compact { controls.frame(maxWidth: max(278, window.width * 0.47)) }
                }
                Divider()
            }
            if !full && side && book.backing?.video != nil {
                HStack {
                    Text("YouTube").font(.headline)
                    Spacer()
                    rewindButton
                    finishVideoButton
                }.padding(.horizontal)
            }
            if book.showImportTip, !full, !book.hasBacking {
                importTip
            }
            if book.showJumpNote, !full {
                notice(localized("This score has D.C., D.S. or coda jumps. Segno doesn’t follow them and plays to the end as written."), closeID: "dismissJumpNote") { book.showJumpNote = false }
            }
            if volume.failed && listenToVolume && !full {
                Text(localized("Check the volume controls. You can still use the on-screen buttons and keyboard."))
                    .font(.footnote).padding(8)
            }
            if let document = book.document {
                content {
                    if let video = book.backing?.video {
                        EmbeddedVideo(bridge: video)
                            .id(ObjectIdentifier(video))
                            .frame(width: splitVideo ? max(200, min(320, window.width * 0.32)) : nil,
                                   height: splitVideo ? nil : 200)
                            .frame(minWidth: 200, minHeight: 200)
                            .accessibilityIdentifier("referenceVideo")
                    }
                    GeometryReader { viewport in
                        // Removing a backing resizes this child while its reader is leaving.
                        // Never request a page from an already closed or replaced document.
                        if book.document === document {
                            let actual = viewport.size
                            let paperSize = book.useRows ? actual : size
                            let displayed = paperSize == size ? layout : book.layout(for: paperSize)
                            paper(document, displayed, size: paperSize) { book.turn($0, size: paperSize) }
                                .frame(width: actual.width, height: actual.height)
                                .onChange(of: actual, initial: true) {
                                    if actual.width > 0 && actual.height > 0 { measuredSize = actual }
                                }
                        }
                    }
                }
                if !full {
                    GeometryReader { track in
                        Color.secondary.opacity(0.18).overlay(alignment: .leading) {
                            let progress = CGFloat(index + 1) / CGFloat(pages.count)
                            Color.accentColor.frame(width: track.size.width * progress)
                        }
                    }
                    .frame(height: 3)
                    if !compact {
                        // Apply can cover Next exactly in a folded window. Keep
                        // the same paper height without a second touch target.
                        if savedDisplay == nil { controls } else { controls.hidden() }
                    }
                    if let session = book.backing, session.active != nil {
                        BackingControls(session: session, pageCount: pages.count, paper: pages[0].tab?.sheet.paper,
                                        wide: session.active?.wide ?? ReadingLayout.isWide(size),
                                        showingTiming: $showingTiming,
                                        showPractice: { choosingBacking = true }, makeCopy: { showingCopy = true })
                    }
                }
            } else {
                ContentUnavailableView(localized("Can’t open score"), systemImage: "doc.badge.ellipsis",
                                       description: Text(localized("Choose another score or check the PDF in the app.")))
            }
        }
        .overlay(alignment: .bottom) {
            if full, let session = book.backing {
                FullScreenTurnBar(session: session)
            }
        }
        .onChange(of: TimingLayout(session: book.backing, pages: pages, responsive: book.useRows), initial: true) { _, value in
            if value.track != nil {
                book.backing?.configure(entries: value.entries, retained: value.retained, responsive: value.responsive)
            }
        }
        .onChange(of: current.isOversized && book.backing?.playing == true, initial: true) { _, blocked in
            if blocked { book.backing?.pause() }
        }
        .onChange(of: current.id, initial: true) { _, entry in
            book.rememberBackingEntry(entry)
        }
        .overlay {
            if savedDisplay != nil { panel(for: current, wide: window.width > window.height) }
        }
    }

    private func paper(_ document: CGPDFDocument, _ layout: ReadingLayout, size: CGSize,
                       turn: @escaping (Int) -> Void) -> some View {
        let current = layout.current
        let action: (() -> Void)? = full ? { openPanel() } : nil
        let sheet = SheetView(document: document, page: current, night: paperTone.isNight(in: scheme),
                              highlightedVisit: book.backing?.highlightedVisit,
                              canGoBack: layout.index > 0, canGoForward: layout.index + 1 < layout.pages.count,
                              turn: turn, showPanel: action)
        return Group {
            if let session = book.backing, session.isTab { TabSheetView(session: session, sheet: sheet) } else { sheet }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if hint || current.isOversized {
                    Text(current.isOversized ? localized("Long line. Swipe up or reduce the size in Score layout.") : localized("Tap the center for layout settings and to exit full screen."))
                        .font(.footnote).padding(10).background(.regularMaterial, in: Capsule())
                        .padding(6).allowsHitTesting(false)
                        .task(id: hint) {
                            guard hint else { return }
                            do { try await Task.sleep(for: .seconds(3)); hint = false } catch { return }
                        }
                }
            }
            .accessibilityAction(.escape) {
                if savedDisplay != nil { closePanel(false) }
                else if full { exitFull() }
                else if previewing { dismiss() }
                else { book.showLibrary() }
            }
            .accessibilityAction(named: localized("Score layout")) { if book.backing?.video == nil { openPanel() } }
            .background {
                PedalKeys(listening: available) { button in
                    available && savedDisplay == nil && book.perform(bindings[button], size: size)
                }
            }
            .onReceive(volume.events) { button in
                guard listenToVolume, savedDisplay == nil else { return }
                book.performVolume(button, bindings: bindings, size: size)
            }
    }

    private func panel(for page: MusicPage, wide: Bool) -> some View {
        ZStack(alignment: wide ? Alignment.trailing : Alignment.bottom) {
                Color.black.opacity(0.04).contentShape(Rectangle()).onTapGesture { closePanel(false) }
                DisplayPanel(book: book, page: page, isFull: full, close: closePanel, exitFull: exitFull)
        }
    }

    @available(iOS 27.1, *)
    @ToolbarContentBuilder private var sideTools: some ToolbarContent {
        ToolbarItem(placement: .navigation) { backButton }.axisBehavior(.verticalPreferred)
        if !previewing {
            ToolbarItem(placement: .topBarTrailing) {
                ScoreMenu(book: book, iconOnly: true)
            }.axisBehavior(.verticalPreferred)
            if showsTimingShortcut {
                ToolbarItem(placement: .topBarTrailing) { backingButton }.axisBehavior(.verticalPreferred)
            }
        }
        if book.backing?.video == nil {
            ToolbarItem(placement: .topBarTrailing) { layoutButton }.axisBehavior(.verticalPreferred)
            ToolbarItem(placement: .topBarTrailing) { fullButton }.axisBehavior(.verticalPreferred)
            if !previewing {
                ToolbarItem(placement: .topBarTrailing) { settingsButton }.axisBehavior(.verticalPreferred)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if !previewing { backButton }
            if let session = book.backing, session.video != nil {
                Text("YouTube").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            } else if previewing {
                Button(localized("Back to editor"), systemImage: "chevron.left") { dismiss() }
                    .accessibilityIdentifier("closePlayback")
            } else {
                ScoreMenu(book: book)
            }
            Spacer()
            if !previewing && showsTimingShortcut { backingButton }
            if previewing || book.backing?.video != nil { rewindButton }
            if book.backing?.video != nil {
                finishVideoButton
            } else {
                layoutButton
                fullButton
            }
            if previewing {
                Text(localized("Preview")).font(.headline).foregroundStyle(.secondary)
            } else if book.backing?.video == nil {
                settingsButton
            }
        }
        .font(.title3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private var layoutButton: some View {
        Button(action: openPanel) { ReaderTool.layout }
            .accessibilityLabel(localized("Score layout")).accessibilityIdentifier("layout")
    }

    private var fullButton: some View {
        Button {
            full = true
            hint = !hintSeen
            hintSeen = true
        } label: {
            ReaderTool.expand
        }.accessibilityLabel(localized("Full screen")).accessibilityIdentifier("fullScreen")
    }

    private var finishVideoButton: some View {
        Button(localized("Close video")) { book.backing?.stopReference() }
            .font(.subheadline.bold()).buttonStyle(.borderedProminent).tint(Color.segnoFill)
            .accessibilityHint(localized("Stops both YouTube video and audio. You can still practice with the saved timing."))
            .accessibilityIdentifier("finishVideo")
    }

    private var settingsButton: some View {
        Button { showingSettings = true } label: {
            ReaderTool.settings
        }
        .accessibilityLabel(localized("Settings"))
        .accessibilityIdentifier("settings")
    }

    private var backButton: some View {
        Button { if previewing { dismiss() } else { book.showLibrary() } } label: {
            Image(systemName: "chevron.backward").font(.headline.bold())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(previewing ? localized("Back to editor") : localized("Back to My scores"))
        .accessibilityIdentifier(previewing ? "closePlayback" : "libraryBack")
    }

    // One route to the same sheet. The compact player and the video transport
    // both put Practice at the bottom while following saved timing.
    private var showsTimingShortcut: Bool {
        guard let session = book.backing else { return true }
        // The transport of a recording has no room for it once the bars are matched.
        if session.isTab { return !session.scoreOnly }
        return !session.followingSaved || session.measuringFirstLine
    }

    private var backingButton: some View {
        Button { choosingBacking = true } label: {
            (book.backing?.isTab == true ? ReaderTool.media : .timing)
                .background {
                    if book.backing?.active == nil && sideToolbarEdge == nil {
                        RoundedRectangle(cornerRadius: 12).fill(Color.segnoFill.opacity(0.09))
                    }
                }
        }
        .accessibilityLabel(localized("Page turn timing and backing tracks"))
        .accessibilityIdentifier("backing")
    }

    private var rewindButton: some View {
        Button { book.rewind() } label: {
            ReaderTool.beginning
        }
        .disabled(book.position == 0 && !book.hasBacking)
        .accessibilityLabel(book.backing?.recording == true ? localized("Finish marking and return to page one") : localized("First page"))
        .accessibilityIdentifier("rewind")
    }

    private func turnButton(_ step: Int, disabled: Bool, action: @escaping (Int) -> Void) -> some View {
        Button { action(step) } label: {
            Image(systemName: step > 0 ? "chevron.right" : "chevron.left")
                .font(.title3.bold())
                .foregroundStyle(step > 0 ? Color.white : .accentColor)
                .frame(width: 64, height: 48)
                .background(step > 0 ? Color.segnoFill : Color.accentColor.opacity(0.12), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(step > 0 ? localized("Next page") : localized("Previous page"))
        .accessibilityIdentifier(step > 0 ? "next" : "previous")
    }
}

private extension EnvironmentValues {
    var sideToolbarEdge: HorizontalEdge? {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge }
        return nil
    }
}

/// Read the playback clock only in this small overlay. Its appearance never
/// changes the available paper height or takes a gesture away from the score.
private struct FullScreenTurnBar: View {
    let session: BackingSession

    var body: some View {
        if let progress = session.nextTurnProgress {
            GeometryReader { bounds in
                ZStack(alignment: .leading) {
                    Color.segnoInk.opacity(0.24)
                    Rectangle()
                        .fill(progress.secondsLeft <= 3 ? Color.segnoGold : Color.accentColor)
                        .frame(width: bounds.size.width * progress.fraction)
                }
            }
            .frame(height: 4)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("fullTurnProgress")
            .accessibilityLabel(localized("Time until next page"))
            .accessibilityValue(localized("%1$@s left", Int(ceil(progress.secondsLeft))))
            .allowsHitTesting(false)
        }
    }
}

/// Takes the keys of a pedal or a hardware keyboard while a score is open.
/// SwiftUI's own focus would give them to the view of the whole app. iOS then shows its keyboard
/// whenever a menu opens, and goes on doing so in the library after the score is closed.
struct PedalKeys: UIViewRepresentable {
    let listening: Bool
    let press: (RemoteButton) -> Bool

    func makeUIView(context: Context) -> KeyView { KeyView() }

    func updateUIView(_ view: KeyView, context: Context) {
        view.press = press
        view.listening = listening
        view.follow()
    }

    final class KeyView: UIView {
        var press: (RemoteButton) -> Bool = { _ in false }
        var listening = false
        /// Nothing is typed here, so this stands where the keyboard would be.
        private let noKeyboard = UIView()
        private var taking: Task<Void, Never>?
        /// Presses that were taken and have not ended.
        private var held: Set<UIPress> = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            // The iPad would otherwise show its bar of shortcuts and leave less room for the paper.
            inputAssistantItem.leadingBarButtonGroups = []
            inputAssistantItem.trailingBarButtonGroups = []
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var canBecomeFirstResponder: Bool { true }
        override var inputView: UIView? { noKeyboard }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            follow()
        }

        @discardableResult override func resignFirstResponder() -> Bool {
            let gone = super.resignFirstResponder()
            if gone {
                // Another view hears of their release.
                held = []
                if listening { follow() }
            }
            return gone
        }

        /// Tries until the keys are where they belong. A dialog closes and a refusal ends without a word to this view.
        func follow() {
            taking?.cancel()
            // Not in the middle of an update by SwiftUI.
            taking = Task { [weak self] in
                while !Task.isCancelled, self?.settled() == false {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }

        /// Takes or leaves the keys. False means that they are still to be taken.
        func settled() -> Bool {
            guard window != nil, listening != isFirstResponder else { return true }
            guard listening else {
                resignFirstResponder()
                return true
            }
            return !covered && becomeFirstResponder()
        }

        /// Whether a dialog, a menu or a panel is in front. The keys are not taken from it.
        /// One that is on its way out no longer counts, so that the pedal is back at once.
        private var covered: Bool {
            var link = next
            while let responder = link, !(responder is UIViewController) { link = responder.next }
            guard let front = (link as? UIViewController)?.presentedViewController else { return false }
            return !front.isBeingDismissed
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let others = presses.filter { !take($0) }
            if !others.isEmpty { super.pressesBegan(others, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let others = released(presses)
            if !others.isEmpty { super.pressesEnded(others, with: event) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let others = released(presses)
            if !others.isEmpty { super.pressesCancelled(others, with: event) }
        }

        /// A press turns once, however long it lasts and however often it is reported meanwhile.
        private func take(_ item: UIPress) -> Bool {
            if held.contains(item) { return true }
            guard let key = item.key else { return false }
            // The end of an earlier press is lost when a pedal is disconnected while it is down.
            held = held.filter { $0.key?.keyCode != key.keyCode }
            guard let button = Self.button(for: key.keyCode, modifiers: key.modifierFlags) else { return false }
            // Return and Space answer what is in front. The music goes on behind it, and so do the other keys.
            if covered, button == .enter || button == .space { return false }
            guard press(button) else { return false }
            held.insert(item)
            return true
        }

        /// The presses whose beginning went to someone else, and whose end does too.
        private func released(_ presses: Set<UIPress>) -> Set<UIPress> {
            presses.filter { held.remove($0) == nil }
        }

        static func button(for code: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags) -> RemoteButton? {
            guard modifiers.isDisjoint(with: [.command, .control, .alternate, .shift]) else { return nil }
            let key: KeyEquivalent? = switch code {
            case .keyboardRightArrow: .rightArrow
            case .keyboardLeftArrow: .leftArrow
            case .keyboardDownArrow: .downArrow
            case .keyboardUpArrow: .upArrow
            case .keyboardPageDown: .pageDown
            case .keyboardPageUp: .pageUp
            case .keyboardSpacebar: .space
            case .keyboardReturnOrEnter, .keypadEnter: .return
            default: nil
            }
            return key.flatMap(RemoteButton.keyboard)
        }
    }
}

private struct TimingLayout: Equatable {
    let sessionID: ObjectIdentifier?
    let track: UUID?
    let entries: [Int]
    let retained: [Int]
    let responsive: Bool

    @MainActor init(session: BackingSession?, pages: [MusicPage], responsive: Bool) {
        sessionID = session.map(ObjectIdentifier.init)
        track = session?.active?.id
        self.responsive = responsive
        entries = track == nil ? [] : pages.map(\.id)
        retained = track == nil ? [] : pages.map { $0.id - $0.visibleStart }
    }
}
