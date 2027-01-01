import CoreGraphics
import Foundation
import Observation

@MainActor @Observable
final class Repertoire {
    let sync: TurnSync
    var editingPlayback = false

    init(sync: TurnSync = TurnSync(), scores: [SavedScore] = []) {
        self.sync = sync
        self.scores = scores
    }

    let shelf = LibraryShelf()
    let covers = ScoreCovers()
    var song: Song { selection?.arrangement ?? .horizon }
    var usingArrangement: Bool { selection?.arrangement != nil }
    private(set) var selection: SavedScore?
    private(set) var scores: [SavedScore] = []
    private(set) var backingLabels: [UUID: String] = [:]
    private(set) var importedPages: [MusicPage] = []
    private var rows: [MusicPage] = []
    private var paper: [PageGeometry]?
    /// The notes of an open tab. Its rows follow the width of the screen.
    private(set) var tune: TabTune?
    @ObservationIgnored private var sheet: (width: CGFloat, part: TabPart, sheet: TabSheet)?
    /// Asks once after an import which of several parts is played.
    var choosingPart = false
    /// Said each time such a tab is opened, until it is closed.
    var showJumpNote = false
    @ObservationIgnored private var packed: (size: CGSize, options: LayoutOptions, fitTallRows: Bool, pages: [MusicPage])?
    var display = ScoreDisplay()
    var useRows: Bool {
        if let backing, backing.active != nil { return !backing.usesLegacyTiming }
        return !display.fixed
    }
    private(set) var document: CGPDFDocument?
    /// Preserve the fixed-layout overlap of each existing arrangement.
    private var fixedOptions = TurnOptions(song: .horizon)
    var fixedOverlap: Int {
        get { fixedOptions.overlap }
        set {
            fixedOptions.overlap = newValue
            fixedOptions.store(for: song, in: .standard)
        }
    }
    private(set) var backing: BackingSession?
    var hasBacking: Bool { backing?.active != nil }
    // Session-only. Never retain a second PDF, player, or rendered page for a bookmark.
    private enum Place {
        case entry(Int)
        case marked(BackingSession.PDFVisit, source: URLResourceValues)
    }
    @ObservationIgnored private var places: [UUID: Place] = [:]
    @ObservationIgnored private var openedPDF: URLResourceValues?
    var keepLastLine = true {
        didSet {
            guard var selection, let document, !usingArrangement else { return }
            selection.paper = paper
            UserDefaults.standard.set(keepLastLine, forKey: "carry.\(selection.id)")
            importedPages = ReadingLayout.fitted(PDFLayout.pages(selection, document: document, overlap: keepLastLine))
        }
    }
    var position = 0

    func storeDisplay() {
        guard let score = selection else { return }
        display.store(score.id)
    }

    func changeMode(fixed: Bool) {
        guard display.fixed != fixed else { return }
        if !hasBacking { position = translated(position, fromFixed: display.fixed, toFixed: fixed) }
        display.fixed = fixed
    }

    private func translated(_ index: Int, fromFixed: Bool, toFixed: Bool) -> Int {
        guard !usingArrangement, fromFixed != toFixed else { return index }
        let source = fromFixed ? importedPages : rows
        let target = toFixed ? importedPages : rows
        guard source.indices.contains(index), let part = source[index].slice?.regions.last else { return 0 }
        return target.firstIndex { page in
            page.slice?.regions.contains { $0.page == part.page && $0.top <= part.top && $0.bottom > part.top } == true
        } ?? 0
    }

    func rememberBackingEntry(_ index: Int) {
        guard hasBacking else { return }
        position = translated(index, fromFixed: !useRows, toFixed: display.fixed)
    }

    func rememberPlace() {
        guard let selection else { return }
        if let visit = backing?.markedPDFVisit, let openedPDF {
            places[selection.id] = .marked(visit, source: openedPDF)
        } else {
            places[selection.id] = .entry(position)
        }
        backing?.keepPractice()
    }

    var editor: SavedScore?
    var showImportTip = false

    func editCurrent() {
        guard let selection, !usingArrangement, tune == nil else { return }
        showImportTip = false
        editor = selection
    }

    var choosingFile = false
    var pendingRemoval: [SavedScore] = []
    private(set) var operation: String?
    private(set) var listFailure: String?
    var loading: Bool { operation != nil }
    var error: String?

    var isReading: Bool {
        editor == nil && !choosingFile && pendingRemoval.isEmpty && !loading && error == nil
    }

    func open(_ score: SavedScore, preview: Bool = false) {
        guard selection?.id != score.id else { return }
        guard !score.slices.isEmpty, let pdf = CGPDFDocument(score.url as CFURL), pdf.isUnlocked, pdf.numberOfPages > 0 else {
            error = localized("Can’t open the saved PDF. Import the original again.")
            return
        }
        var score = score, notes: TabTune?, recounted = false
        if score.tab != nil {
            guard let tune = try? TabFile.read(Data(contentsOf: score.sourceURL)) else {
                error = localized("Can’t open the saved tab. Import the file again.")
                return
            }
            recounted = TabCover.fit(&score, to: tune)
            notes = tune
        }
        rememberPlace()
        showImportTip = false
        choosingPart = false
        showJumpNote = notes?.hasJumps == true
        tune = notes
        sheet = nil
        document = pdf
        // Compare the file we opened, not a replacement already at its URL when we leave.
        openedPDF = preview || notes != nil ? nil : try? score.url.resourceValues(
            forKeys: [.fileResourceIdentifierKey, .generationIdentifierKey])
        // Old metadata had no geometry. Inspect it only here, never when a turn is saved.
        paper = score.paper ?? (1...pdf.numberOfPages).compactMap { index in
            pdf.page(at: index).map { PageGeometry($0, song: score.arrangement) }
        }
        arrange(score, preview: preview, recounted: recounted)
        if !preview {
            switch places.removeValue(forKey: score.id) {
            case .entry(let entry):
                let limit = score.arrangement?.lines.count ?? (useRows ? rows.count : importedPages.count)
                if (0..<limit).contains(entry) { position = entry }
            case .marked(let visit, let source):
                if openedPDF?.fileResourceIdentifier?.isEqual(source.fileResourceIdentifier) == true,
                   openedPDF?.generationIdentifier?.isEqual(source.generationIdentifier) == true {
                    backing?.returnToPDFVisit(visit)
                }
            case nil: break
            }
            backing?.returnToPractice()
            shelf.visited(score.id)
            Task {
                if await ScoreLibrary.shared.addMissingCover(to: score) { covers.replaced(score.id) }
            }
        }
    }

    private func arrange(_ score: SavedScore, preview: Bool = false, recounted: Bool = false) {
        packed = nil
        backing?.disconnect()
        backing = BackingSession(score: score, preview: preview, clock: tune.map(TabClock.init), recounted: recounted)
        if !preview { backing?.restoreScoreTiming() }
        selection = score
        if let arrangement = score.arrangement { fixedOptions = TurnOptions(song: arrangement, defaults: .standard) }
        display = ScoreDisplay.load(score)
        if tune != nil {
            importedPages = []
            rows = []
        } else if score.arrangement == nil {
            keepLastLine = UserDefaults.standard.object(forKey: "carry.\(score.id)") as? Bool ?? true
            if let document {
                if score.rowSlices != nil, let first = paper?.first, first.opening == nil,
                   let page = document.page(at: 1), let scan = PageScan(page) {
                    paper?[0].opening = scan.opening(using: PrintedDirections(source: score.url))
                }
                var source = score
                source.paper = paper
                source.slices = score.rowSlices ?? score.slices
                rows = PDFLayout.pages(source, document: document, overlap: false, hideTitle: score.rowSlices != nil)
            }
        } else { importedPages = []; rows = [] }
        position = 0
    }

    func loadScores() async {
        guard selection == nil, !loading else { return }
        operation = localized("Loading scores")
        listFailure = nil
        defer { operation = nil; resumeWaitingFiles(); hasReadShelf = true }
        do {
            scores = try await ScoreLibrary.shared.list()
            #if DEBUG && targetEnvironment(simulator)
            if let folder = ProcessInfo.processInfo.environment["TABTURN_TEST_IMPORT"] {
                let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil)
                for file in files where file.pathExtension == "pdf" {
                    let score = try await ScoreLibrary.shared.importPDF(from: file)
                    if let song = score.arrangement, !scores.contains(where: { $0.arrangement == song }) {
                        scores.append(score)
                    } else {
                        try await ScoreLibrary.shared.remove(score)
                    }
                }
                if let score = scores.first(where: { $0.arrangement == .horizon }) { try await attachTestAudio(to: score) }
            }
            #endif
            backingLabels = await ScoreLibrary.shared.backingLabels(for: scores)
        }
        catch { listFailure = error.localizedDescription }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func attachTestAudio(to score: SavedScore) async throws {
        guard let path = ProcessInfo.processInfo.environment["TABTURN_TEST_AUDIO"] else { return }
        let store = BackingStore(score: score)
        let track = try await store.importAudio(URL(filePath: path))
        try store.save([track] + store.load())
    }
    #endif

    /// Files other apps have handed over, in the order they came.
    private var received: [URL] = []
    private var hasReadShelf = false
    /// Those of them that an earlier launch had left behind.
    private var leftBehind = Set<URL>()
    /// Names of the copies some window waits for or imports. Another window leaves them alone.
    private static var claimed = Set<String>()
    private static let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
    private static let secondTry = URL.temporaryDirectory.appending(path: "SecondTry", directoryHint: .isDirectory)
    /// They wait for the shelf to be read and for whatever is being edited or asked.
    var canTakeFile: Bool { !received.isEmpty && hasReadShelf && isReading && !choosingPart }

    func receive(_ url: URL) {
        guard url.isFileURL, !Self.isHandedOver(url) || Self.claimed.insert(url.lastPathComponent).inserted else { return }
        received.append(url)
        takeNextFile()
    }

    /// The app may end while files wait or while one is read. They get one more try,
    /// so that a file which ends the app cannot do it at every launch.
    private func resumeWaitingFiles() {
        func files(in folder: URL) -> [URL] {
            func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
            let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
            return (found ?? []).filter { !Self.claimed.contains($0.lastPathComponent) }.sorted { date($0) < date($1) }
        }
        for url in files(in: Self.secondTry) {
            try? FileManager.default.removeItem(at: url)
            let isTab = TabFile.extensions.contains(url.pathExtension.lowercased())
            error = isTab ? TabFileError.unreadable.localizedDescription : ScoreLibraryError.invalidPDF.localizedDescription
        }
        let waiting = files(in: Self.inbox)
        Self.claimed.formUnion(waiting.map(\.lastPathComponent))
        leftBehind.formUnion(waiting)
        received = waiting + received
    }

    /// iOS puts copies from other apps into this folder of the app.
    static func isHandedOver(_ url: URL) -> Bool {
        isIn(inbox, url)
    }

    private static func isIn(_ folder: URL, _ url: URL) -> Bool {
        url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
    }

    func takeNextFile() {
        guard canTakeFile else { return }
        backing?.pause()
        let url = received.removeFirst()
        guard leftBehind.remove(url) != nil else { add(url); return }
        let moved = Self.secondTry.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: Self.secondTry, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: moved)
            add(moved)
        } catch {
            Self.claimed.remove(url.lastPathComponent)
            self.error = error.localizedDescription
        }
    }

    func add(_ url: URL, copyOf original: SavedScore? = nil, openAfterImport: Bool = true) {
        guard !loading else { return }
        let isTab = original == nil && TabFile.extensions.contains(url.pathExtension.lowercased())
        operation = isTab ? localized("Opening the tab") : original == nil ? localized("Importing PDF") : localized("Making a copy")
        Task {
            defer {
                operation = nil
                // The library has its own copy now. A file one has picked is never touched.
                if Self.isHandedOver(url) || Self.isIn(Self.secondTry, url) {
                    try? FileManager.default.removeItem(at: url)
                    Self.claimed.remove(url.lastPathComponent)
                }
                takeNextFile()
            }
            do {
                let score = isTab ? try await ScoreLibrary.shared.importTab(from: url)
                    : try await ScoreLibrary.shared.importPDF(from: url, copyOf: original)
                #if DEBUG && targetEnvironment(simulator)
                if original == nil, ProcessInfo.processInfo.environment["TABTURN_TEST_OPEN_PDF"] == url.path {
                    try await attachTestAudio(to: score)
                }
                #endif
                if original == nil { ScoreDisplay.applyImportDefault(to: score) }
                scores.insert(score, at: 0)
                if !openAfterImport {
                    shelf.search = ""
                    shelf.filter = .all
                    return
                }
                open(score)
                guard selection?.id == score.id, !usingArrangement else { return }
                if original != nil {
                    // The musician explicitly chose “Edit a copy”.
                    editCurrent()
                } else if let tune {
                    choosingPart = tune.tracks.count(where: \.isPlayable) > 1
                } else {
                    showImportTip = !UserDefaults.standard.bool(forKey: "scanNoticeSeen")
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    func rescanCopy() {
        guard let original = selection, original.canRescanCopy, !loading else { return }
        backing?.pause()
        operation = localized("Making a copy")
        Task {
            defer { operation = nil }
            do {
                let copy = try await ScoreLibrary.shared.rescanCopy(of: original)
                var fitted = display
                fitted.fixed = false
                fitted.store(copy.id)
                scores.insert(copy, at: 0)
                shelf.filter = .all
                shelf.search = ""
                open(copy)
            } catch { self.error = error.localizedDescription }
        }
    }

    func makePracticeCopy(timing: ScoreTiming?, rate: Double) async throws {
        guard let original = selection, !loading else { throw ScoreLibraryError.missingScore }
        backing?.pause()
        operation = localized("Creating practice copy")
        defer { operation = nil }
        let copy = try await ScoreLibrary.shared.practiceCopy(of: original, using: timing, rate: rate)
        display.store(copy.id)
        if original.arrangement == nil { UserDefaults.standard.set(keepLastLine, forKey: "carry.\(copy.id)") }
        scores.insert(copy, at: 0)
        if timing != nil { backingLabels[copy.id] = localized("Turns saved") }
        shelf.filter = .all
        shelf.search = ""
        open(copy)
    }

    func rename(_ score: SavedScore, to title: String) async throws {
        guard !loading else { return }
        operation = localized("Saving title")
        defer { operation = nil }
        let updated = try await ScoreLibrary.shared.rename(score.id, to: title)
        if let index = scores.firstIndex(where: { $0.id == score.id }) { scores[index] = updated }
        if shelf.matches([updated]).isEmpty { shelf.search = "" }
        if selection?.id == score.id { selection = updated }
    }

    // Incoming data never seeks, stops audio or replaces an in-progress edit.
    func acceptsTurns(for score: SavedScore) -> Bool {
        guard !loading, editor?.id != score.id, !pendingRemoval.contains(where: { $0.id == score.id }) else { return false }
        guard selection?.id == score.id else { return true }
        guard let backing, !editingPlayback, !backing.playing, !backing.recording,
              !backing.measuringFirstLine, !backing.loading, backing.page == 0, position == 0,
              backing.seconds == 0, backing.loopStart == nil else { return false }
        return backing.active == nil || (backing.scoreOnly && backing.followingSaved)
    }

    func receivedTurns(_ updated: SavedScore, replacing original: SavedScore) async {
        guard let index = scores.firstIndex(of: original) else { return }
        places[updated.id] = nil
        scores[index] = updated
        if selection?.id == updated.id, acceptsTurns(for: original) {
            let localDisplay = display
            arrange(updated)
            display = localDisplay
        }
        let labels = await ScoreLibrary.shared.backingLabels(for: [updated])
        if scores.contains(updated) { backingLabels[updated.id] = labels[updated.id] }
    }

    func updatedCopyIdentity(_ score: SavedScore) {
        guard let index = scores.firstIndex(where: { $0.id == score.id }) else { return }
        scores[index].syncVariant = score.syncVariant
        if selection?.id == score.id { selection?.syncVariant = score.syncVariant }
    }

    func addSyncedCopy(_ score: SavedScore) async {
        guard !scores.contains(where: { $0.id == score.id }) else { return }
        ScoreDisplay.applyImportDefault(to: score)
        scores.insert(score, at: 0)
        backingLabels[score.id] = localized("Turns saved")
    }

    func refreshBackingLabel() async {
        guard let score = selection else { return }
        let labels = await ScoreLibrary.shared.backingLabels(for: [score])
        if scores.contains(where: { $0.id == score.id }) { backingLabels[score.id] = labels[score.id] }
    }

    func save(_ edited: SavedScore) async throws {
        var edited = edited
        if edited.rowSlices != selection?.rowSlices || edited.slices != selection?.slices {
            edited.hasEditedOrder = true
        }
        let addedRows = selection?.rowSlices == nil && edited.rowSlices != nil
        try await ScoreLibrary.shared.save(edited)
        places[edited.id] = nil
        if let index = scores.firstIndex(where: { $0.id == edited.id }) { scores[index] = edited }
        arrange(edited)
        if addedRows { display.fixed = false; storeDisplay() }
    }

    func remove(_ requested: [SavedScore]) async {
        guard !loading, !requested.isEmpty else { return }
        operation = localized("Deleting scores")
        defer { operation = nil }
        var removed = Set<UUID>()
        var failed: [String] = []
        for score in requested where !removed.contains(score.id) {
            do {
                try await ScoreLibrary.shared.remove(score)
                removed.insert(score.id)
                backingLabels[score.id] = nil
                UserDefaults.standard.removeObject(forKey: "display.\(score.id)")
                UserDefaults.standard.removeObject(forKey: "carry.\(score.id)")
                BackingSession.forgetLastTrack(for: score.id)
            } catch {
                failed.append("‘\(score.title)’: \(error.localizedDescription)")
            }
        }
        if let selection, removed.contains(selection.id) { showLibrary() }
        for id in removed {
            // Only now, for a score that was open has just been left.
            places[id] = nil
            BackingSession.forgetPractice(for: id)
            covers.forget(id)
        }
        scores.removeAll { removed.contains($0.id) }
        shelf.forget(removed)
        if let first = failed.first {
            error = failed.count == 1 ? first : localized("Couldn’t delete %1$@.\n%2$@", failed.count, first)
        }
    }

    /// Another part of the same tab. Its bars keep their times, so the place is kept too.
    func play(_ part: TabPart) {
        guard var score = selection, let tune, score.tab != part else { return }
        score.tab = part
        if let bars = score.rowSlices {
            for (index, visit) in tune.visits.enumerated() where bars.indices.contains(index) {
                score.rowSlices?[index].rests = tune.tracks[part.track].bars[visit.bar].allSatisfy(\.isRest)
            }
        }
        selection = score
        packed = nil
        if let index = scores.firstIndex(where: { $0.id == score.id }) { scores[index] = score }
        Task {
            do { try await ScoreLibrary.shared.save(score) }
            catch { self.error = error.localizedDescription }
        }
    }

    /// Smaller music is laid out for a wider sheet, so that a row holds more bars.
    private func tabPages(_ tune: TabTune, _ part: TabPart, bars: [ScoreSlice], size: CGSize) -> [MusicPage] {
        let width = max(240, size.width * 100 / CGFloat(min(max(display.options.percent, 40), 100)))
        if sheet?.width != width || sheet?.part != part {
            sheet = (width, part, TabSheet(TabPaper(tune, track: part.track, words: part.words, width: width)))
        }
        return ReadingLayout.tab(sheet!.sheet, bars: bars, size: size, options: display.options).pages
    }

    func layout(for size: CGSize) -> ReadingLayout {
        if useRows {
            let options = display.options
            let pages: [MusicPage]
            // A freshly opened PDF may have a title above a joined system.
            // Keep all its parts on screen even before a clock is connected.
            let fitTallRows = hasBacking || (!usingArrangement && selection?.rowSlices != nil)
            if let packed, packed.options == options && packed.size == size && packed.fitTallRows == fitTallRows {
                pages = packed.pages
            } else if let tune, let part = selection?.tab, let bars = selection?.rowSlices {
                pages = tabPages(tune, part, bars: bars, size: size)
                packed = (size, options, fitTallRows, pages)
            } else {
                pages = ReadingLayout.responsive(song: selection?.arrangement, rows: rows, size: size,
                                                 options: options, position: position, fitTallRows: fitTallRows).pages
                packed = (size, options, fitTallRows, pages)
            }
            if let backing, backing.active != nil {
                return ReadingLayout(pages: pages, position: backing.page)
            }
            return ReadingLayout(pages: pages, position: pages.lastIndex { $0.id <= position } ?? 0)
        }
        if let backing, let track = backing.active {
            let pages: [MusicPage]
            if usingArrangement {
                let wide = track.wide ?? ReadingLayout.isWide(size)
                pages = ReadingLayout(song: song, wide: wide, position: 0, overlap: fixedOverlap).pages
            } else { pages = importedPages }
            return ReadingLayout(pages: pages, position: backing.page)
        }
        if !usingArrangement { return ReadingLayout(pages: importedPages, position: position) }
        return ReadingLayout(song: song, size: size, position: position, overlap: fixedOverlap)
    }

    func turn(_ step: Int, size: CGSize) {
        let layout = layout(for: size)
        let next = layout.index + step
        guard layout.pages.indices.contains(next) else { return }
        if let backing, backing.active != nil {
            backing.turn(to: next, wide: backing.active?.wide ?? ReadingLayout.isWide(size))
        } else {
            position = layout.pages[next].id
        }
    }

    /// A queued output-volume notification might arrive after YouTube has opened.
    /// Check the live bridge again before routing the mapped action.
    @discardableResult func performVolume(_ button: RemoteButton, bindings: RemoteBindings, size: CGSize) -> Bool {
        guard button == .volumeUp || button == .volumeDown,
              bindings.acceptsVolume(videoOpen: backing?.video != nil) else { return false }
        return perform(bindings[button], size: size)
    }

    func perform(_ action: TurnAction, size: CGSize) -> Bool {
        if let step = action.step {
            turn(step, size: size)
            return true
        }
        guard action == .playPause, let backing, backing.active != nil else { return false }
        backing.togglePlay()
        return true
    }

    func rewind() {
        if hasBacking { backing?.rewind(); return }
        position = 0
    }

    func showLibrary() {
        rememberPlace()
        backing?.disconnect()
        backing = nil
        rewind()
        importedPages = []
        rows = []
        paper = nil
        packed = nil
        tune = nil
        sheet = nil
        choosingPart = false
        showJumpNote = false
        document = nil
        openedPDF = nil
        showImportTip = false
        selection = nil
    }
}
