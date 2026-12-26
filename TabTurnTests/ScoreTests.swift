import XCTest
import SwiftUI
@testable import TabTurn

extension Song {
    var fixtureURL: URL {
        let file = self == .start ? "시작 [tab].pdf" : "TalkFile_수평선 베이스.pdf"
        return URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: file)
    }

    var document: CGPDFDocument? { CGPDFDocument(fixtureURL as CFURL) }
}

final class ScoreTests: XCTestCase {
    @MainActor func testPaperAccessibilityTurnsUseTheDisplayedScoreAndRespectZoom() async throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 150)).writePDF(to: file) { pdf in
            for n in 1...2 {
                pdf.beginPage()
                pdf.cgContext.fill(CGRect(x: 20, y: 50, width: n * 100, height: 2))
            }
        }
        let score = try await ScoreLibrary.shared.importPDF(from: file)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        book.changeMode(fixed: true)
        defer { book.showLibrary() }
        let host = UIHostingController(rootView: Reader(book: book))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(findSheet(in: host.view))
        let paper = try XCTUnwrap(scroll.viewForZooming(in: scroll))
        func action(_ direction: TurnAction) -> UIAccessibilityCustomAction? {
            paper.accessibilityCustomActions?.first { $0.name == direction.title }
        }
        XCTAssertTrue(paper.isAccessibilityElement)
        XCTAssertNil(action(.previous))
        let next = try XCTUnwrap(action(.next))
        scroll.setZoomScale(2, animated: false)
        XCTAssertEqual(next.actionHandler?(next), false)
        XCTAssertEqual(book.position, 0)
        scroll.setZoomScale(1, animated: false)
        XCTAssertEqual(next.actionHandler?(next), true)
        XCTAssertEqual(book.position, 1)
        host.view.layoutIfNeeded()
        XCTAssertNil(action(.next))
        let previous = try XCTUnwrap(action(.previous))
        XCTAssertEqual(previous.actionHandler?(previous), true)
        XCTAssertEqual(book.position, 0)
        scroll.discardSheet()
        XCTAssertEqual(previous.actionHandler?(previous), false)
    }

    @MainActor func testNewScoreDefaultOnlyAppliesOnImportAndPreservesManualCopies() async throws {
        let key = "importRowLimit"
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: key)
        let song = try await ScoreLibrary.shared.importPDF(from: Song.start.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(song) }
        let fresh = try await ScoreLibrary.shared.importPDF(from: Song.start.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(fresh) }
        defer {
            defaults.set(original, forKey: key)
            defaults.removeObject(forKey: "display.\(fresh.id)")
        }
        defaults.set(3, forKey: key)
        XCTAssertEqual(ScoreDisplay.load(song).options.rowLimit, 0)
        ScoreDisplay.applyImportDefault(to: fresh)
        defaults.set(2, forKey: key)
        XCTAssertEqual(ScoreDisplay.load(fresh).options.rowLimit, 3)
        let manual = SavedScore(title: "직접 붙인 악보", slices: fresh.slices)
        ScoreDisplay.applyImportDefault(to: manual)
        XCTAssertTrue(ScoreDisplay.load(manual).fixed)
        XCTAssertNil(defaults.object(forKey: "display.\(manual.id)"))
    }

    @MainActor func testSwitchingScoresRestoresSecondPassAndNeverStartsAClock() async throws {
        let a = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(a) }
        let b = try await ScoreLibrary.shared.importPDF(from: Song.start.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(b) }
        let book = Repertoire()
        book.open(a)
        book.position = 11
        book.open(a)
        XCTAssertEqual(book.position, 11)
        book.open(b)
        XCTAssertEqual(book.position, 0)
        book.showLibrary()
        book.open(a)
        XCTAssertEqual(book.position, 11)
        XCTAssertFalse(book.backing?.playing == true)
    }

    @MainActor func testManualTurnsIncludePreviousLastLineWithoutMovingTheEntryPoint() async throws {
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        let wide = CGSize(width: 900, height: 390)
        book.changeMode(fixed: true)
        let pages = book.layout(for: wide).pages
        XCTAssertEqual(pages[5].id, 11)
        XCTAssertEqual(pages[5].lines.first?.bars, 42...45)
        XCTAssertEqual(pages[6].lines.first?.bars, 26...29)
        XCTAssertEqual(pages[6].label, "46–51마디")
    }

    @MainActor func testResponsiveRotationAndKeyboardPreserveSecondVisitWithoutATimer() async throws {
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        XCTAssertTrue(book.useRows)
        book.display.options.rowLimit = 2
        let wide = CGSize(width: 900, height: 630)
        for _ in 0..<10 { book.turn(1, size: wide) }
        XCTAssertEqual(book.layout(for: wide).current.id, 11)
        let narrow = CGSize(width: 390, height: 720)
        book.display.options.rowLimit = 0
        XCTAssertTrue(book.layout(for: narrow).current.lines.indices.contains(11))
        XCTAssertFalse(book.perform(.playPause, size: narrow))
        XCTAssertEqual(book.position, 11)
        XCTAssertFalse(book.backing?.playing == true)
        book.display.options.rowLimit = 2
        XCTAssertTrue(book.perform(.next, size: wide))
        XCTAssertTrue(book.perform(.next, size: wide))
        XCTAssertTrue(book.layout(for: wide).current.lines.indices.contains(13))
        XCTAssertEqual(book.position, 13)
    }

    func testHorizonPlaysOnlyTheSecondEndingAfterTheReturn() {
        let lines = Song.horizon.lines
        let bars = lines.flatMap { Array($0.bars) }
        XCTAssertEqual(bars, Array(1...45) + Array(22...29) + Array(46...76))
        XCTAssertEqual(lines.filter { $0.bars.lowerBound == 22 }.map(\.sourcePage), [2, 2])
    }

    @MainActor func testChangingDisplayDoesNotRewriteOriginalOrLegacyCues() async throws {
        let score = try await ScoreLibrary.shared.importPDF(from: Song.start.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let store = BackingStore(score: score)
        var track = BackingTrack(name: "저장된 넘김", source: .youtube("M7lc1UVf-VE"))
        track.cues = [6, 12, 18]
        track.wide = false
        try store.save([track])
        let originals = [score.url, store.folder.appending(path: "score.json"), store.folder.appending(path: "backings.json")]
        let before = try originals.map { try Data(contentsOf: $0) }
        let book = Repertoire()
        book.open(score)
        defer { UserDefaults.standard.removeObject(forKey: "display.\(score.id)") }
        book.display.options.overlap = 2
        book.display.options.percent = 70
        book.storeDisplay()
        book.showLibrary()
        book.open(score)
        XCTAssertEqual(book.display.options.overlap, 2)
        XCTAssertEqual(book.display.options.percent, 70)
        let session = try XCTUnwrap(book.backing)
        try session.select(track)
        session.seek(12)
        for size in [CGSize(width: 400, height: 740), CGSize(width: 900, height: 340)] {
            XCTAssertEqual(book.layout(for: size).current.id, 11)
        }
        book.showLibrary()
        XCTAssertEqual(try originals.map { try Data(contentsOf: $0) }, before)
    }

    func testStartAlreadyHasItsRepeatedSectionsWrittenOut() {
        let bars = Song.start.lines.flatMap { Array($0.bars) }
        XCTAssertEqual(bars, Array(1...86))
    }

    func testRepeatUsesTheSecondPassAndOnlyBar55AddsABeat() {
        let score = BeatMap(song: .horizon)
        XCTAssertEqual(score.starts[5], 84)
        XCTAssertEqual(score.starts[11], 180)
        XCTAssertEqual(score.starts[13], 212)
        XCTAssertEqual(score.starts[16], 248)
        XCTAssertEqual(score.starts[17], 261)
        XCTAssertEqual(score.end, 337)
        XCTAssertEqual(BeatMap(song: .start).end, 344)
    }

    func testEarlyTurnsRetainThePlayingLineWithoutCountingItTwice() {
        for song in Song.allCases {
            let map = BeatMap(song: song)
            for size in [CGSize(width: 390, height: 680), CGSize(width: 951, height: 669)] {
                for overlap in 0...2 {
                    var options = TurnOptions(song: song)
                    options.overlap = overlap
                    let plan = TurnPlan(map: map, size: size, options: options)
                    let pages = plan.pages
                    XCTAssertEqual(pages.first?.id, 0)
                    XCTAssertEqual(pages.last?.lines.endIndex, song.lines.count)
                    for i in pages.indices.dropFirst() {
                        let previousEnd = pages[i - 1].lines.endIndex
                        XCTAssertEqual(pages[i].id, previousEnd - overlap)
                        XCTAssertGreaterThan(pages[i].lines.endIndex, previousEnd)
                        XCTAssertEqual(plan.entryBeat(i), map.starts[previousEnd])
                    }
                    for beat in 0..<map.end {
                        let layout = plan.layout(at: beat)
                        XCTAssertTrue(layout.current.lines.indices.contains(map.line(at: beat)))
                    }
                }
            }
        }
    }

    func testOneBarPreviewTurnsAt45Then29InTheRepeat() {
        let plan = TurnPlan(map: BeatMap(song: .horizon), size: CGSize(width: 900, height: 390),
                            options: TurnOptions(song: .horizon))
        XCTAssertEqual(plan.layout(at: 175).current.label, "38–45마디")
        XCTAssertEqual(plan.layout(at: 176).current.label, "42–45 → 22–25마디")
        XCTAssertEqual(plan.layout(at: 208).current.label, "26–29 → 46–48마디")
    }

    @MainActor func testBothImportedScoresRecognizeTheArrangementAndEveryReferencedRegion() async throws {
        for song in Song.allCases {
            let score = try await ScoreLibrary.shared.importPDF(from: song.fixtureURL)
            addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
            let saved = try await ScoreLibrary().list().first { $0.id == score.id }
            let book = Repertoire()
            book.open(try XCTUnwrap(saved))
            XCTAssertTrue(book.usingArrangement)
            XCTAssertEqual(book.song, song)
            XCTAssertFalse(book.perform(.playPause, size: CGSize(width: 382, height: 644)))
            let pdf = try XCTUnwrap(book.document)
            for line in song.lines {
                let page = try XCTUnwrap(pdf.page(at: line.sourcePage))
                let box = page.getBoxRect(.mediaBox)
                let bottom = box.height / box.width * 1000
                XCTAssertTrue(line.y.lowerBound >= 0 && line.y.upperBound <= bottom)
            }
        }
    }

    func testEveryLayoutPreservesBothScoresInPerformanceOrder() {
        let sizes = [CGSize(width: 382, height: 644), CGSize(width: 951, height: 669),
                     CGSize(width: 669, height: 951),
                     CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834),
                     CGSize(width: 380, height: 420)]
        for song in Song.allCases {
            for size in sizes {
                let pages = ReadingLayout(song: song, size: size, position: 0).pages
                XCTAssertEqual(pages.flatMap { $0.lines.indices }, Array(song.lines.indices))
                for line in song.lines.indices {
                    let layout = ReadingLayout(song: song, size: size, position: line)
                    XCTAssertTrue(layout.current.lines.indices.contains(line))
                }
            }
        }
    }

    @MainActor func testResizingReaderFitsThePageInTheWindow() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.isHidden = false
        defer { window.isHidden = true }
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        let host = UIHostingController(rootView: Reader(book: book))
        host.safeAreaRegions = []
        container.addChild(host)
        let view = try XCTUnwrap(host.view)
        container.view.addSubview(view)
        host.didMove(toParent: container)
        let frames = [("padPortrait", CGSize(width: 834, height: 1194)),
                      ("padLandscape", CGSize(width: 1194, height: 834)),
                      ("smallWindow", CGSize(width: 380, height: 420)),
                      ("outer", CGSize(width: 382, height: 644)),
                      ("inner", CGSize(width: 669, height: 951)),
                      ("innerWide", CGSize(width: 951, height: 669)),
                      ("outerAgain", CGSize(width: 382, height: 644))]
        for (name, size) in frames {
            view.frame = CGRect(origin: .zero, size: size)
            view.layoutIfNeeded()
            let paper = try XCTUnwrap(findSheet(in: view))
            let frame = paper.convert(paper.bounds, to: view)
            XCTAssertTrue(view.bounds.contains(frame), name)
            XCTAssertEqual(frame.width, size.width, accuracy: 1, name)
            XCTAssertGreaterThan(frame.height, size.height * 0.65, name)
            if name == "smallWindow" {
                XCTAssertLessThan(frame.minY, 70, "Keep the title above the paper and controls below it")
                XCTAssertGreaterThan(size.height - frame.maxY, 48)
            }
            let image = UIGraphicsImageRenderer(size: size).image { context in
                view.layer.render(in: context.cgContext)
            }
            let evidence = XCTAttachment(image: image)
            evidence.name = name
            evidence.lifetime = .keepAlways
            add(evidence)
        }
    }

    @MainActor private func findSheet(in view: UIView) -> SheetScrollView? {
        if let sheet = view as? SheetScrollView { return sheet }
        for child in view.subviews {
            if let sheet = findSheet(in: child) { return sheet }
        }
        return nil
    }
}
