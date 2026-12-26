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
    private var rows: [MusicPage] = [] { didSet { closedRows = nil } }
    @ObservationIgnored private var closedRows: [MusicPage]?
    private var paper: [PageGeometry]?
    @ObservationIgnored private var packed: (size: CGSize, options: LayoutOptions, fitTallRows: Bool, flows: Bool, pages: [MusicPage])?
    var display = ScoreDisplay()
    var useRows: Bool {
        if let backing, backing.active != nil { return !backing.usesLegacyTiming }
        return !display.fixed
    }
    /// Set only when the player chose flowing paper and there are times to flow by.
    var flowStarts: [Double]? { display.flow && useRows ? backing?.flowStarts : nil }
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
    @ObservationIgnored private var places: [UUID: Int] = [:]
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

    private func rememberPlace() {
        guard let selection else { return }
        places[selection.id] = position
    }

    var editor: SavedScore?
    var showImportTip = false

    func editCurrent() {
        guard let selection, !usingArrangement else { return }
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
        rememberPlace()
        showImportTip = false
        document = pdf
        // Old metadata had no geometry. Inspect it only here, never when a turn is saved.
        paper = score.paper ?? (1...pdf.numberOfPages).compactMap { index in
            pdf.page(at: index).map { PageGeometry($0, song: score.arrangement) }
        }
        arrange(score, preview: preview)
        if !preview {
            let limit = score.arrangement?.lines.count ?? (useRows ? rows.count : importedPages.count)
            if let entry = places[score.id], (0..<limit).contains(entry) { position = entry }
            shelf.visited(score.id)
            Task {
                if await ScoreLibrary.shared.addMissingCover(to: score) { covers.replaced(score.id) }
            }
        }
    }

    private func arrange(_ score: SavedScore, preview: Bool = false) {
        packed = nil
        backing?.disconnect()
        backing = BackingSession(score: score, preview: preview)
        if !preview { backing?.restoreScoreTiming() }
        selection = score
        if let arrangement = score.arrangement { fixedOptions = TurnOptions(song: arrangement, defaults: .standard) }
        display = ScoreDisplay.load(score)
        if score.arrangement == nil {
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
        defer { operation = nil }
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

    func add(_ url: URL, copyOf original: SavedScore? = nil, openAfterImport: Bool = true) {
        guard !loading else { return }
        operation = original == nil ? localized("Importing PDF") : localized("Making a copy")
        Task {
            defer { operation = nil }
            do {
                let score = try await ScoreLibrary.shared.importPDF(from: url, copyOf: original)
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
            places[id] = nil
            covers.forget(id)
        }
        scores.removeAll { removed.contains($0.id) }
        shelf.forget(removed)
        if let first = failed.first {
            error = failed.count == 1 ? first : localized("Couldn’t delete %1$@.\n%2$@", failed.count, first)
        }
    }

    private var flowingRows: [MusicPage] {
        if let closedRows { return closedRows }
        guard let document else { return rows }
        let closed = PDFLayout.closedUp(rows, document: document)
        closedRows = closed
        return closed
    }

    func layout(for size: CGSize) -> ReadingLayout {
        if useRows {
            let options = display.options
            let pages: [MusicPage]
            // A freshly opened PDF may have a title above a joined system.
            // Keep all its parts on screen even before a clock is connected.
            let fitTallRows = hasBacking || (!usingArrangement && selection?.rowSlices != nil)
            let flows = flowStarts != nil
            if let packed, packed.options == options && packed.size == size && packed.fitTallRows == fitTallRows
                && packed.flows == flows {
                pages = packed.pages
            } else {
                pages = flows ? ReadingLayout.flowing(song: selection?.arrangement, rows: flowingRows, size: size, options: options).pages
                    : ReadingLayout.responsive(song: selection?.arrangement, rows: rows, size: size,
                                               options: options, position: position, fitTallRows: fitTallRows).pages
                packed = (size, options, fitTallRows, flows, pages)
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
        document = nil
        showImportTip = false
        selection = nil
    }
}
