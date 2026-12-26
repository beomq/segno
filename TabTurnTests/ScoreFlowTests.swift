import UIKit
import XCTest
@testable import TabTurn

final class ScoreFlowTests: XCTestCase {
    private let windows = [CGSize(width: 390, height: 560), CGSize(width: 844, height: 250), CGSize(width: 466, height: 470),
                           CGSize(width: 890, height: 430), CGSize(width: 669, height: 760)]

    func testRowsKeepTheirTimeWhateverTheirHeight() throws {
        let starts = [2.0, 4, 10, 11, 15], tops = [0.0, 100, 140, 400, 460]
        let flow = try XCTUnwrap(ScoreFlow(starts: starts, tops: tops))
        XCTAssertEqual(flow.position(at: 0), 0, "The first row waits through the intro")
        for (start, top) in zip(starts, tops) { XCTAssertEqual(flow.position(at: start), top, accuracy: 1e-9) }
        XCTAssertEqual(flow.position(at: 900), 460, "The last row stays")
        var previous = -1.0
        for step in 0...1600 {
            let time = Double(step) / 100, position = flow.position(at: time), row = flow.visit(at: time)
            XCTAssertGreaterThanOrEqual(position, max(previous, 0))
            XCTAssertGreaterThanOrEqual(position, tops[row] - 1e-9)
            if row + 1 < tops.count { XCTAssertLessThanOrEqual(position, tops[row + 1] + 1e-9) }
            previous = position
        }
        for start in starts.dropFirst().dropLast() {
            let before = (flow.position(at: start) - flow.position(at: start - 1e-4)) / 1e-4
            let after = (flow.position(at: start + 1e-4) - flow.position(at: start)) / 1e-4
            XCTAssertEqual(before, after, accuracy: 0.1, "The pace may change, but never with a jolt")
        }
    }

    func testARepeatGoesOnDownwardsAndARestFlowsSlowly() throws {
        let song = Song.horizon
        let layout = ReadingLayout.flowing(song: song, rows: [], size: windows[0], options: LayoutOptions())
        XCTAssertEqual(layout.pages.map(\.id), Array(song.lines.indices))
        let paper = FlowPaper(pages: layout.pages, size: windows[0], scale: 3)
        // Visits 11 and 12 print bars 22–29 again.
        XCTAssertEqual(song.lines[11].bars, song.lines[5].bars)
        var starts = song.lines.indices.map { Double($0) * 6 }
        for visit in 3..<starts.count { starts[visit] += 24 }
        let flow = try XCTUnwrap(ScoreFlow(starts: starts, tops: paper.frames.map { Double($0.minY) }))
        XCTAssertGreaterThan(flow.position(at: starts[11]), flow.position(at: starts[10]))
        XCTAssertGreaterThan(flow.position(at: starts[13]), flow.position(at: starts[12]))
        func pace(_ visit: Int) -> Double {
            let middle = (starts[visit] + starts[visit + 1]) / 2
            return flow.position(at: middle + 0.5) - flow.position(at: middle - 0.5)
        }
        XCTAssertTrue(song.lines[2].rests)
        XCTAssertGreaterThan(pace(2), 0)
        XCTAssertLessThan(pace(2) * 4, pace(1))
    }

    func testMissingOrMixedUpTimesNeverMoveThePaperByGuessing() throws {
        XCTAssertNil(ScoreFlow(starts: [], tops: [0, 50]))
        XCTAssertNil(ScoreFlow(starts: [0, 4, 4], tops: [0, 50, 90]))
        XCTAssertNil(ScoreFlow(starts: [0, 4], tops: [0, 0]))
        let partial = try XCTUnwrap(ScoreFlow(starts: [0, 4], tops: [0, 50, 90, 130]))
        XCTAssertEqual(partial.position(at: 60), 50, "Rows without a time stay ahead")
        XCTAssertEqual(ScoreFlow(starts: [3], tops: [0, 50])?.position(at: 60), 0)
    }

    func testUnevenSamplesRunSmoothlyAndARealSeekIsImmediate() {
        var clock = SteadyClock()
        XCTAssertFalse(clock.rest(at: 0.1))
        var previous = clock.time
        for frame in 1...240 {
            let media = 0.1 + Double(frame) / 60
            let reported = (media * 10).rounded(.down) / 10
            XCTAssertFalse(clock.advance(to: reported, after: 1.0 / 60, rate: 1))
            XCTAssertGreaterThan(clock.time, previous)
            XCTAssertEqual(clock.time, media, accuracy: 0.11)
            previous = clock.time
        }
        XCTAssertTrue(clock.advance(to: 40, after: 1.0 / 60, rate: 1))
        XCTAssertEqual(clock.time, 40)
        XCTAssertTrue(clock.rest(at: 2))
        XCTAssertEqual(clock.time, 2)
    }

    func testThePresentRowIsNeverCutAndTheNextOneIsInSight() {
        for size in windows {
            for song in Song.allCases {
                for options in [LayoutOptions(), LayoutOptions(percent: 60, rowLimit: 3, overlap: 2, gap: 24)] {
                    let pages = ReadingLayout.flowing(song: song, rows: [], size: size, options: options).pages
                    let paper = FlowPaper(pages: pages, size: size, scale: 3)
                    XCTAssertEqual(paper.frames.count, song.lines.count)
                    XCTAssertGreaterThanOrEqual(paper.readingLine, size.height / 3 - 0.5)
                    XCTAssertLessThanOrEqual(paper.readingLine, size.height / 2 + 0.5)
                    for (row, next) in zip(paper.frames, paper.frames.dropFirst()) {
                        XCTAssertLessThanOrEqual(paper.readingLine + row.height, size.height + 1, "Whole when it starts")
                        XCTAssertGreaterThanOrEqual(paper.readingLine + row.minY - next.minY, -1, "Whole until its time is over")
                        XCTAssertLessThan(next.minY, row.maxY, "Neighbours share a gap")
                        XCTAssertLessThan(paper.readingLine + next.minY - row.minY, size.height)
                    }
                }
            }
        }
    }

    func testOnlyRowsThatTouchAStretchAreFound() {
        let pages = ReadingLayout.flowing(song: .start, rows: [], size: windows[0], options: LayoutOptions()).pages
        let paper = FlowPaper(pages: pages, size: windows[0], scale: 2)
        for top in stride(from: -200, through: paper.frames.last!.maxY + 200, by: 37) {
            let found = paper.rows(from: top, to: top + 300)
            let expected = paper.frames.indices.filter { paper.frames[$0].maxY > top && paper.frames[$0].minY < top + 300 }
            XCTAssertEqual(Array(found), expected)
        }
        XCTAssertTrue(FlowPaper().rows(from: 0, to: 100).isEmpty)
    }

    @MainActor func testBlankPaperIsShortenedWithoutLosingInk() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            for top in [60, 200] {
                for line in 0..<5 { context.cgContext.fill(CGRect(x: 20, y: top + line * 7, width: 360, height: 1)) }
            }
            context.cgContext.fill(CGRect(x: 190, y: 570, width: 20, height: 8)) // A page number.
        }
        let document = try TestScorePDF.document(data)
        func row(_ index: Int, _ top: Double, _ bottom: Double) -> MusicPage {
            var page = MusicPage(slice: ScoreSlice(page: 1, top: top, bottom: bottom), index: index)
            page.regions = [ScoreRegion(page: 1, top: top, bottom: bottom, aspect: 1.5)]
            return page
        }
        func ink(_ row: MusicPage) throws -> Int {
            let size = CGSize(width: 400, height: 400 * row.regions.totalHeight)
            let image = try XCTUnwrap(SheetRenderer().image(document: document, content: .joined(row.regions), size: size, scale: 1))
            let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
            return stride(from: 0, to: bytes.count, by: 4).count { bytes[$0] < 128 }
        }
        let rows = [row(0, 0.05, 0.25), row(1, 0.25, 1), row(2, 0.7, 0.9)]
        let closed = PDFLayout.closedUp(rows, document: document)
        XCTAssertEqual(closed[1].regions.count, 2, "The staff and the page number move together")
        XCTAssertLessThan(closed[1].regions.totalHeight, rows[1].regions.totalHeight / 4)
        for (before, after) in zip(rows, closed).prefix(2) {
            XCTAssertGreaterThan(try ink(before), 1000)
            XCTAssertEqual(try ink(after), try ink(before), accuracy: 40)
            XCTAssertLessThan(after.regions.totalHeight, before.regions.totalHeight)
        }
        XCTAssertEqual(closed[2].regions, rows[2].regions, "An empty row keeps its place")
    }

    func testLayoutsSavedBeforeFlowingKeepTheirSizeAndTurnPages() throws {
        let old = Data(#"{"fixed":true,"options":{"percent":75,"rowLimit":3,"overlap":2,"gap":24}}"#.utf8)
        var display = try JSONDecoder().decode(ScoreDisplay.self, from: old)
        XCTAssertEqual(display, ScoreDisplay(fixed: true, options: LayoutOptions(percent: 75, rowLimit: 3, overlap: 2, gap: 24)))
        XCTAssertFalse(display.flow)
        display.flow = true
        XCTAssertEqual(try JSONDecoder().decode(ScoreDisplay.self, from: JSONEncoder().encode(display)), display)
    }

    @MainActor func testFlowingIsKeptForOneScoreAndNeedsTimes() async throws {
        let score = try await arrangedScore(.start)
        let other = try await arrangedScore(.start, pdf: TestScorePDF.other)
        for id in [score.id, other.id] { addTeardownBlock { UserDefaults.standard.removeObject(forKey: "display.\(id)") } }
        let size = windows[0]
        let book = Repertoire()
        defer { book.showLibrary() }
        book.open(score)
        let turned = book.layout(for: size).pages.map(\.id)
        book.display.flow = true
        book.storeDisplay()
        XCTAssertNil(book.flowStarts)
        XCTAssertEqual(book.layout(for: size).pages.map(\.id), turned, "Without times the pages turn as before")

        let session = try XCTUnwrap(book.backing)
        try session.useScoreClock()
        session.configure(entries: turned, retained: turned.map { _ in 0 }, responsive: true)
        session.togglePlay()
        session.seek(8)
        session.recordNextTurn(pageCount: turned.count, wide: false)
        XCTAssertNil(book.flowStarts, "Marking needs still paper")
        session.pause()
        session.rewind()
        XCTAssertNotNil(book.flowStarts)
        XCTAssertEqual(book.layout(for: size).pages.map(\.id), Array(Song.start.lines.indices))
        book.display.flow = false
        XCTAssertNil(book.flowStarts)
        XCTAssertEqual(book.layout(for: size).pages.map(\.id), turned)

        book.open(other)
        XCTAssertFalse(book.display.flow)
        book.open(score)
        XCTAssertTrue(book.display.flow)
    }

    @MainActor private func session(_ score: SavedScore, lead: Double = 0, method: RecordingMethod? = .line,
                                    now: @escaping () -> ContinuousClock.Instant) throws -> BackingSession {
        var timing = RowTiming(score: score)
        for visit in 1..<timing.order.count { try timing.mark(visit: visit, at: Double(visit) * 4) }
        let session = BackingSession(score: score, preview: true, now: now)
        try session.selectForPlayback(BackingTrack(name: "Flow", source: .score, lead: lead, rowTiming: timing, method: method))
        session.configure(entries: Array(timing.order.indices), retained: timing.order.map { _ in 0 }, responsive: true, flowing: true)
        return session
    }

    @MainActor func testTheLiveClockFollowsRatePauseSeekAndLoopBetweenSamples() throws {
        var now = ContinuousClock.now
        let session = try session(SavedScore(title: "Clock", slices: (1...6).map { ScoreSlice(page: $0) })) { now }
        defer { session.disconnect() }
        XCTAssertEqual(session.flowStarts, [0, 4, 8, 12, 16, 20])
        session.changeRate(0.5)
        session.togglePlay()
        now = now.advanced(by: .seconds(3))
        XCTAssertEqual(session.liveSeconds, 1.5, accuracy: 1e-6)
        XCTAssertEqual(session.seconds, 0, "Looking at the clock must not move it")
        session.pause()
        now = now.advanced(by: .seconds(60))
        XCTAssertEqual(session.liveSeconds, 1.5, accuracy: 1e-6)
        session.changeRate(1)
        session.seek(5)
        session.markLoop()
        session.seek(9)
        session.markLoop()
        session.togglePlay()
        now = now.advanced(by: .seconds(30))
        XCTAssertEqual(session.liveSeconds, 9, "Wait at the end of a loop for the jump to its start")
        session.tick()
        XCTAssertEqual(session.liveSeconds, 5, accuracy: 1e-6)
    }

    @MainActor func testATakeMarkedAlongMediaFlowsOnceEveryRowHasATime() throws {
        let score = SavedScore(title: "Media", slices: (1...4).map { ScoreSlice(page: $0) })
        let session = BackingSession(score: score, preview: true)
        defer { session.disconnect() }
        var timing = RowTiming(score: score)
        for visit in 1...3 {
            try timing.mark(visit: visit, at: Double(visit) * 5)
            session.disconnect()
            try session.select(BackingTrack(name: "Media", source: .youtube("M7lc1UVf-VE"), rowTiming: timing, method: .line))
            session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
            XCTAssertFalse(session.followingSaved)
            XCTAssertEqual(session.flowStarts, visit == 3 ? [0, 5, 10, 15] : nil)
        }
        try session.selectForPlayback(BackingTrack(name: "Score", source: .score, rowTiming: timing, method: .line))
        XCTAssertNotNil(session.flowStarts)
        session.resumeMarking()
        XCTAssertNil(session.flowStarts, "Going on with a take needs still paper")
    }

    @MainActor func testAHeldRowReturnsAtTheNextRowAndTurningEarlyHasNoEffect() throws {
        var slices = (1...6).map { ScoreSlice(page: $0) }
        slices[2].rests = true
        for method in [RecordingMethod.line, nil] {
            var now = ContinuousClock.now
            let session = try session(SavedScore(title: "Hold", slices: slices), lead: 2, method: method) { now }
            defer { session.disconnect() }
            session.togglePlay()
            now = now.advanced(by: .seconds(7.9))
            session.tick()
            XCTAssertEqual(session.page, 1, "The row on the reading line is the row being played")
            session.turn(to: 4, wide: false)
            XCTAssertEqual(session.heldVisit, 4)
            now = now.advanced(by: .seconds(0.05))
            session.tick()
            XCTAssertEqual(session.page, 4)
            now = now.advanced(by: .seconds(0.1))
            session.tick()
            XCTAssertNil(session.heldVisit)
            XCTAssertEqual(session.page, 2)
        }
    }

    @MainActor private struct Stage {
        let view: FlowScrollView
        let window: UIWindow
        let sheet: FlowingSheet
        let session: BackingSession

        func show(held: Int? = nil, reduceMotion: Bool = false) {
            view.show(FlowSheetView(sheet: sheet, reduceMotion: reduceMotion, held: held ?? session.heldVisit,
                                    rest: session.playing ? nil : session.seconds))
            view.layoutIfNeeded()
            CATransaction.flush()
        }
    }

    @MainActor private func stage(rows count: Int, sliver: Int? = nil, renderer: SheetRenderer = SheetRenderer(),
                                  now: @escaping () -> ContinuousClock.Instant) throws -> Stage {
        let size = windows[0]
        let score = SavedScore(title: "Stage", slices: (0..<count).map { ScoreSlice(page: $0 % 4 + 1, top: 0.1, bottom: 0.3) })
        let session = try session(score, now: now)
        addTeardownBlock { @MainActor in session.disconnect() }
        let rows = score.slices.enumerated().map { index, slice in
            var page = MusicPage(slice: slice, index: index)
            let bottom = index == sliver ? 0.1001 : index % 3 == 0 ? 0.3 : 0.24
            page.regions = [ScoreRegion(page: slice.page, top: 0.1, bottom: bottom, aspect: 1.5)]
            return page
        }
        let pages = ReadingLayout.flowing(song: nil, rows: rows, size: size, options: LayoutOptions()).pages
        let sheet = FlowingSheet(document: try TestScorePDF.document(), pages: pages,
                                 starts: try XCTUnwrap(session.flowStarts), session: session, turn: { _ in })
        let view = FlowScrollView(renderer: renderer)
        view.frame = CGRect(origin: .zero, size: size)
        // Rows are only drawn in a window that belongs to a scene.
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.frame = view.frame
        window.addSubview(view)
        window.isHidden = false
        addTeardownBlock { @MainActor in view.discardSheet(); window.isHidden = true }
        return Stage(view: view, window: window, sheet: sheet, session: session)
    }

    @MainActor func testFramesMoveFinishedRowsAndHoldOnlyThoseNearby() throws {
        var now = ContinuousClock.now
        var draws = 0
        let renderer = SheetRenderer { context, page in draws += 1; context.drawPDFPage(page) }
        let stage = try stage(rows: 300, renderer: renderer) { now }
        stage.show()
        XCTAssertFalse(stage.view.isRunning, "Paused paper costs no frames")
        let first = stage.view.position
        stage.session.togglePlay()
        stage.show()
        XCTAssertTrue(stage.view.isRunning)
        let paper = FlowPaper(pages: stage.sheet.pages, size: stage.view.bounds.size, scale: stage.view.traitCollection.displayScale)
        var last = first, most = 0
        for _ in 0..<1200 {
            now = now.advanced(by: .milliseconds(50))
            stage.view.beat(after: 0.05)
            CATransaction.flush()
            XCTAssertGreaterThanOrEqual(stage.view.position, last)
            XCTAssertLessThan(stage.view.position - last, 20, "The paper moves without a jump")
            last = stage.view.position
            most = max(most, stage.view.heldRows.count)
        }
        XCTAssertEqual(stage.view.position, paper.frames[15].minY, accuracy: 1)
        XCTAssertLessThan(most, 24, "A long score holds no more rows than a short one")
        // Four PDF pages in two heights: a repeated row is the same picture.
        XCTAssertTrue((1...12).contains(draws), "\(draws) drawings of the PDF")
        stage.session.pause()
        stage.show()
        XCTAssertFalse(stage.view.isRunning)
        XCTAssertEqual(stage.view.position, last, accuracy: 1, "Pause stops the paper where it is")
        stage.session.seek(200)
        stage.show()
        XCTAssertEqual(stage.view.position, paper.frames[50].minY, accuracy: 1)
    }

    @MainActor func testARowThinnerThanAPixelDoesNotEmptyThePaper() throws {
        var now = ContinuousClock.now
        let stage = try stage(rows: 6, sliver: 2) { now }
        stage.show()
        XCTAssertTrue(stage.view.heldRows.contains(0))
        let first = stage.view.position
        stage.session.togglePlay()
        stage.show()
        now = now.advanced(by: .seconds(13))
        stage.view.beat(after: 13)
        XCTAssertGreaterThan(stage.view.position, first)
        XCTAssertTrue(stage.view.heldRows.contains(3))
    }

    @MainActor func testTimesThatCannotFlowTurnPagesAsBefore() async throws {
        for starts in [[4.0, 4, 9], [12, 8, 16], [0, 5, .infinity]] { XCTAssertFalse(ScoreFlow.rises(starts)) }
        // A saved take with its intro at the second row is refused when it is read, so the score has no times.
        let score = try await arrangedScore(.start)
        var timing = RowTiming(score: score)
        try timing.setFirstLine(start: 3, end: 8, score: score)
        for visit in 2..<timing.order.count { try timing.mark(visit: visit, at: Double(visit) * 8) }
        timing.stopPredicting()
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(timing)) as? [String: Any])
        XCTAssertNoThrow(try JSONDecoder().decode(RowTiming.self, from: JSONSerialization.data(withJSONObject: saved)))
        saved["recordedStart"] = 8
        let mixed = try JSONSerialization.data(withJSONObject: saved)
        XCTAssertThrowsError(try JSONDecoder().decode(RowTiming.self, from: mixed))

        let size = windows[0]
        let book = Repertoire()
        defer { book.showLibrary() }
        book.open(score)
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: "display.\(score.id)") }
        let turned = book.layout(for: size)
        book.display.flow = true
        XCTAssertNil(book.flowStarts)
        XCTAssertEqual(book.layout(for: size).pages.map(\.id), turned.pages.map(\.id))
        XCTAssertFalse(turned.current.lines.isEmpty, "The rows are still on the screen")
    }

    @MainActor func testAFingerTakesThePaperUntilTheNextRow() throws {
        var now = ContinuousClock.now
        let stage = try stage(rows: 12) { now }
        func play(_ seconds: Double) {
            for _ in 0..<Int((seconds * 20).rounded()) {
                now = now.advanced(by: .milliseconds(50))
                stage.session.tick()
                stage.view.beat(after: 0.05)
            }
        }
        stage.session.togglePlay()
        stage.show()
        play(5)
        stage.view.scrollViewWillBeginDragging(stage.view)
        stage.view.contentOffset.y += 260
        let taken = stage.view.position
        play(2.9)
        XCTAssertEqual(stage.view.position, taken)
        play(1.6)
        let paper = FlowPaper(pages: stage.sheet.pages, size: stage.view.bounds.size, scale: stage.view.traitCollection.displayScale)
        XCTAssertGreaterThan(stage.view.position, paper.frames[2].minY - 1)
        XCTAssertLessThan(stage.view.position, paper.frames[3].minY)

        stage.session.turn(to: 6, wide: false)
        stage.show()
        play(1)
        XCTAssertEqual(stage.view.position, paper.frames[6].minY, accuracy: 1, "A turned row stands still")
        play(1.6)
        stage.show()
        play(1)
        XCTAssertLessThan(stage.view.position, paper.frames[4].minY)
    }

    @MainActor func testReducedMotionStepsAndVoiceOverHearsRowsNotFrames() throws {
        var now = ContinuousClock.now
        let stage = try stage(rows: 8) { now }
        let paper = FlowPaper(pages: stage.sheet.pages, size: stage.view.bounds.size, scale: stage.view.traitCollection.displayScale)
        stage.session.togglePlay()
        stage.show(reduceMotion: true)
        var seen = Set<CGFloat>(), spoken: [String] = []
        for _ in 0..<200 {
            now = now.advanced(by: .milliseconds(50))
            stage.view.beat(after: 0.05)
            seen.insert(stage.view.position)
            if let value = stage.view.accessibilityValue, spoken.last != value { spoken.append(value) }
        }
        XCTAssertEqual(seen.count, 3)
        for position in seen { XCTAssertTrue(paper.frames.contains { abs($0.minY - position) < 1 }) }
        XCTAssertEqual(spoken, ["현재 1번째 줄", "현재 2번째 줄", "현재 3번째 줄"])
        XCTAssertEqual(stage.view.accessibilityIdentifier, "paper")
        XCTAssertTrue(stage.view.accessibilityTraits.contains(.image))
    }

    @MainActor func testClosingTheScoreReleasesItsRowsAndStopsTheFrames() throws {
        let stage = try stage(rows: 12) { .now }
        stage.session.togglePlay()
        stage.show()
        XCTAssertFalse(stage.view.heldRows.isEmpty)
        FlowSheetView.dismantleUIView(stage.view, coordinator: ())
        XCTAssertTrue(stage.view.heldRows.isEmpty)
        XCTAssertFalse(stage.view.isRunning)
        stage.view.beat(after: 0.05)
        XCTAssertTrue(stage.view.heldRows.isEmpty)
    }
}
