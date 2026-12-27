import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import TabTurn

final class TabReaderTests: XCTestCase {
    private let windows = [CGSize(width: 390, height: 600), CGSize(width: 844, height: 280), CGSize(width: 466, height: 520),
                           CGSize(width: 951, height: 520), CGSize(width: 669, height: 760)]

    private func paper(_ data: Data = TestTabs.song, width: CGFloat) throws -> (TabTune, TabPaper) {
        let tune = try TabFile.read(data)
        return (tune, TabPaper(tune, track: 0, words: tune.singer(for: 0), width: width))
    }

    func testWordsStandAtTheirOwnBeatAndNeverTouch() throws {
        for width: CGFloat in [300, 390, 669, 951, 1300] {
            let (tune, paper) = try paper(width: width)
            XCTAssertEqual(paper.rows.flatMap(\.bars).map(\.visit), Array(tune.visits.indices))
            for (index, row) in paper.rows.enumerated() {
                XCTAssertLessThanOrEqual(row.bars.count, paper.style.most)
                let end = try XCTUnwrap(row.bars.last)
                if index + 1 < paper.rows.count { XCTAssertEqual(end.x + end.width, width - paper.style.margin, accuracy: 0.5, "Rows end at the same line") }
                let words = paper.places.filter { $0.row == index && $0.marks.first?.isWord == true }.map { $0.marks[0] }
                for (word, next) in zip(words, words.dropFirst()) {
                    let space = next.center.x - word.center.x - (TabPaper.measure(word.text, word.size) + TabPaper.measure(next.text, next.size)) / 2
                    XCTAssertGreaterThan(space, 0, "\(word.text) \(next.text) at \(width)")
                }
                for bar in row.bars {
                    let digits = bar.beats.filter { !$0.beat.isRest }.map { bar.x(at: $0.at) }
                    for (x, next) in zip(digits, digits.dropFirst()) { XCTAssertGreaterThan(next - x, paper.style.digit * 0.7) }
                }
            }
            // Bar 6: the bass holds a half note while five syllables are sung.
            let bar = paper.rows.flatMap(\.bars)[5]
            XCTAssertEqual(bar.words.map(\.text), ["물", "결", "도", "노", "래", "하", "고"])
            XCTAssertEqual(bar.words.map(\.at), [0.5, 0.75, 1, 1.5, 2, 3, 3.5])
            XCTAssertEqual(bar.x(at: bar.words[4].at), bar.x(at: bar.beats[1].at), accuracy: 1e-6, "Together where they sound together")
        }
    }

    func testWordsStayOverBarsOfRestAndTheRepeatSingsItsOwnVerse() throws {
        let (_, paper) = try paper(width: 390)
        XCTAssertEqual(paper.rows[0].bars[0].words.map(\.text).joined(), "강물이흐르네")
        XCTAssertEqual(paper.rows[0].bars[0].beats.count, 1)
        var tune = try TabFile.read(TestTabs.bass51)
        tune.tracks[0].bars[1][0].words = ["one", "two"]
        let again = TabPaper(tune, track: 0, words: 0, width: 951).rows.flatMap(\.bars)
        XCTAssertEqual([again[1], again[3]].map { $0.words.first?.text }, ["one", "two"])
        XCTAssertEqual([again[1], again[3]].map(\.number), [2, 2])
        let silent = TabPaper(tune, track: 0, words: nil, width: 951)
        XCTAssertLessThan(silent.rows[1].height, TabPaper(tune, track: 0, words: 0, width: 951).rows[1].height, "Without words there is no gap for them")
    }

    func testEveryWindowShowsWholeRowsAndEveryBar() throws {
        let (tune, _) = try paper(width: 390)
        let bars = TabCover.bars(of: tune, track: 0)
        for size in windows {
            for options in [LayoutOptions(), LayoutOptions(percent: 60, rowLimit: 0, overlap: 0, gap: 16), LayoutOptions(percent: 100, rowLimit: 3, overlap: 1, gap: 16)] {
                let width = size.width * 100 / CGFloat(options.percent)
                let sheet = TabSheet(TabPaper(tune, track: 0, words: 1, width: width))
                let pages = ReadingLayout.tab(sheet, bars: bars, size: size, options: options).pages
                XCTAssertEqual(pages.first?.id, 0)
                XCTAssertEqual(pages.last?.visibleEnd, tune.visits.count)
                for (page, next) in zip(pages, pages.dropFirst()) {
                    XCTAssertGreaterThan(next.id, page.id)
                    XCTAssertLessThanOrEqual(next.id, page.visibleEnd)
                }
                for page in pages {
                    let tab = try XCTUnwrap(page.tab)
                    XCTAssertLessThanOrEqual(tab.height * size.width * page.widthFraction / width, size.height + 0.5)
                    XCTAssertEqual(tab.frames(in: size, fraction: page.widthFraction).count, page.visibleEnd - page.visibleStart)
                    if options.rowLimit > 0 { XCTAssertLessThanOrEqual(tab.rows.count, options.rowLimit) }
                }
            }
        }
    }

    @MainActor private func imported(_ data: Data, as name: String) async throws -> SavedScore {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        let url = file.appending(path: name)
        try data.write(to: url)
        let score = try await ScoreLibrary.shared.importTab(from: url)
        addTeardownBlock {
            try await ScoreLibrary.shared.remove(score)
            UserDefaults.standard.removeObject(forKey: "display.\(score.id)")
        }
        return score
    }

    @MainActor func testAnImportedTabIsKeptAndPlaysByItsOwnClock() async throws {
        let score = try await imported(TestTabs.bass51, as: "some file.gp5")
        XCTAssertEqual(score.title, "Along the River 5")
        XCTAssertEqual(score.rowSlices?.count, 6)
        let listed = try await ScoreLibrary.shared.list()
        XCTAssertTrue(listed.contains(score))
        XCTAssertTrue(FileManager.default.fileExists(atPath: score.coverURL.path))
        XCTAssertEqual(try Data(contentsOf: score.sourceURL), TestTabs.bass51)

        let book = Repertoire()
        defer { book.showLibrary() }
        book.open(score)
        XCTAssertNil(book.error)
        let session = try XCTUnwrap(book.backing), clock = try XCTUnwrap(session.clock)
        XCTAssertTrue(session.followingSaved)
        XCTAssertEqual(session.clockLength, clock.end)
        let size = windows[0]
        var pages = book.layout(for: size).pages
        XCTAssertEqual(pages[0].label, "1–3 → 2 → 4–5마디", "A repeat is played out, and said so")
        XCTAssertNotNil(pages[0].tab)
        book.display.options.rowLimit = 1
        pages = book.layout(for: size).pages
        XCTAssertGreaterThan(pages.count, 2)
        session.configure(entries: pages.map(\.id), retained: pages.map { $0.id - $0.visibleStart }, responsive: true)
        for (page, entry) in pages.map(\.id).enumerated() {
            session.seek(clock.starts[entry])
            XCTAssertEqual(session.page, page, "The screen turns with its first bar")
            XCTAssertEqual(session.highlightedVisit, entry)
        }
        XCTAssertNil(session.timingWarning)
        XCTAssertNil(session.scoreTiming, "The file's times are not marks to be saved")
    }

    @MainActor func testTheClockSlowsPausesAndLoopsWholeBars() async throws {
        let score = try await imported(TestTabs.bass51, as: "loop.gp5")
        let clock = TabClock(try TabFile.read(TestTabs.bass51))
        var now = ContinuousClock.now
        let session = BackingSession(score: score, clock: clock) { now }
        defer { session.disconnect() }
        session.restoreScoreTiming()
        session.configure(entries: Array(0..<6), retained: Array(repeating: 0, count: 6), responsive: true)
        session.changeRate(0.5)
        session.togglePlay()
        now = now.advanced(by: .seconds(4))
        XCTAssertEqual(session.liveSeconds, 2, accuracy: 1e-6)
        XCTAssertEqual(session.seconds, 0, "Looking at the clock must not move it")
        session.pause()
        now = now.advanced(by: .seconds(60))
        XCTAssertEqual(session.liveSeconds, 2, accuracy: 1e-6)
        session.changeRate(1)
        session.seek(clock.starts[1] + 0.9)
        session.markLoop()
        XCTAssertEqual(session.loopStart, clock.starts[1])
        session.seek(clock.starts[2] + 0.2)
        session.markLoop()
        XCTAssertEqual(session.loopEnd, clock.starts[3])
        XCTAssertEqual(session.seconds, clock.starts[1])
        session.togglePlay()
        now = now.advanced(by: .seconds(60))
        XCTAssertEqual(clock.place(at: session.liveSeconds).visit, 2, "Nothing beyond the loop lights up")
        session.tick()
        let round = clock.starts[3] - clock.starts[1]
        XCTAssertEqual(session.seconds, clock.starts[1] + 60.0.truncatingRemainder(dividingBy: round), accuracy: 1e-6, "Round and round without falling behind")
        XCTAssertTrue(session.playing)
        session.clearLoop()
        now = now.advanced(by: .seconds(60))
        session.tick()
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.seconds, clock.end, accuracy: 1e-6)
    }

    @MainActor func testATurnMovesARestingClockAndOnlyLooksAheadWhilePlaying() async throws {
        let score = try await imported(TestTabs.bass51, as: "turn.gp5")
        let clock = TabClock(try TabFile.read(TestTabs.bass51))
        var now = ContinuousClock.now
        let session = BackingSession(score: score, clock: clock) { now }
        defer { session.disconnect() }
        session.restoreScoreTiming()
        session.configure(entries: Array(0..<6), retained: Array(repeating: 0, count: 6), responsive: true)
        session.turn(to: 3, wide: false)
        XCTAssertEqual(session.seconds, clock.starts[3])
        session.togglePlay()
        session.turn(to: 5, wide: false)
        now = now.advanced(by: .seconds(1))
        session.tick()
        XCTAssertEqual(session.seconds, clock.starts[3] + 1, accuracy: 1e-6, "The beat goes on")
        XCTAssertEqual(session.page, 5, "The page looked at stays")
        now = now.advanced(by: .seconds(clock.starts[4] - clock.starts[3]))
        session.tick()
        XCTAssertEqual(session.page, 4, "Until the clock reaches another one")
    }

    @MainActor func testARecordingFollowsTheTabFromOneTap() async throws {
        let score = try await imported(TestTabs.bass51, as: "along.gp5")
        let file = TabClock(try TabFile.read(TestTabs.bass51))
        let audio = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        try TestTabs.silence(seconds: 40).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = BackingSession(score: score, clock: file)
        defer { session.disconnect() }
        session.restoreScoreTiming()
        session.configure(entries: Array(0..<6), retained: Array(repeating: 0, count: 6), responsive: true)
        try await session.addAudio(audio)
        session.configure(entries: Array(0..<6), retained: Array(repeating: 0, count: 6), responsive: true)
        session.update(time: 0, length: 40, running: false)
        XCTAssertNil(session.clock, "Nothing lights up before the first tap")
        XCTAssertNil(session.highlightedVisit)
        XCTAssertFalse(session.followingSaved)
        session.lines = [0, 3]
        XCTAssertEqual(session.tapBar, 0)

        session.update(time: 9, length: 40, running: false)
        session.mark(bar: 1)
        XCTAssertTrue(session.followingSaved)
        XCTAssertEqual(try XCTUnwrap(session.clock).starts[1], 9, accuracy: 1e-9)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.tapBar, 1, "The bar just tapped, until the next line is nearer")
        session.update(time: 9 + file.starts[2] + 0.01, length: 40, running: false)
        XCTAssertEqual(session.page, 3, "The page turns by the tempo of the file")

        // The recording breathes: the next line begins half a second later than the file says.
        let late = 9 + file.starts[3] - file.starts[1] + 0.5
        session.update(time: late, length: 40, running: false)
        session.mark(bar: 3)
        XCTAssertEqual(session.active?.bars, [1: 9, 3: late])
        XCTAssertEqual(try XCTUnwrap(session.clock).starts[4], late + file.starts[4] - file.starts[3], accuracy: 1e-9)
        // A mark that contradicts others replaces them.
        session.update(time: 5, length: 40, running: false)
        session.mark(bar: 3)
        XCTAssertEqual(session.active?.bars, [3: 5])

        let again = BackingSession(score: score, clock: file)
        XCTAssertEqual(again.tracks.first?.bars, [3: 5])
        XCTAssertNil(again.tracks.first?.rowTiming, "Times worked out from the file are not stored")
        XCTAssertNil(again.scoreTiming)

        session.update(time: 5 + 0.5, length: 40, running: false)
        session.stopReference()
        XCTAssertTrue(session.scoreOnly)
        XCTAssertEqual(session.seconds, file.starts[3], accuracy: 1e-9, "Without the recording one goes on at the same bar")
        try session.selectForPlayback(try XCTUnwrap(session.tracks.first))
        XCTAssertEqual(session.seconds, 5, accuracy: 1e-9)
        session.clearBars()
        XCTAssertNil(session.clock)
        XCTAssertNil(session.tracks.first?.bars)
    }

    /// Sixteen bars of two seconds, two on each line, and a silent recording.
    @MainActor private func along(_ seconds: Double = 40) async throws -> BackingSession {
        let data = TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", repeats: 16))
        let score = try await imported(data, as: "along.gp")
        let session = BackingSession(score: score, clock: TabClock(try TabFile.read(data)))
        session.restoreScoreTiming()
        let audio = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        try TestTabs.silence(seconds: Int(seconds)).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        try await session.addAudio(audio)
        session.configure(entries: Array(0..<16), retained: Array(repeating: 0, count: 16), responsive: true)
        session.lines = Array(stride(from: 0, to: 16, by: 2))
        session.update(time: 0, length: seconds, running: false)
        return session
    }

    @MainActor func testATapMeansTheNearestLineAndTwoAtOnceAreOne() async throws {
        let session = try await along()
        defer { session.disconnect() }
        func tap(_ time: Double) { session.update(time: time, length: 40, running: false); session.mark(bar: session.tapBar) }
        tap(6)
        tap(6.15)
        XCTAssertEqual(session.active?.bars, [0: 6], "A finger that bounces")
        session.mark(bar: session.tapBar)
        XCTAssertEqual(session.active?.bars, [0: 6], "Resting and tapping again")
        tap(6.25 + 0.3)
        XCTAssertEqual(session.active?.bars, [0: 6.55], "A second try corrects its own line")
        tap(6.55 + 4 + 0.2)
        XCTAssertEqual(session.active?.bars, [0: 6.55, 2: 10.75], "A late tap keeps its line")
        XCTAssertEqual(session.clock?.starts[2], 10.75)
        tap(6.55 + 8 - 0.3)
        XCTAssertEqual(session.active?.bars?[4], 14.25, "An early one too")
        session.update(time: 14.25 + 2.1, length: 40, running: false)
        XCTAssertEqual(session.tapBar, 6)
    }

    /// Fifteen bars of rest: the first bar one hears may stand in the middle of a line.
    @MainActor func testABarChosenWithinALineIsCorrectedByTheNextTap() async throws {
        let session = try await along()
        defer { session.disconnect() }
        session.update(time: 8, length: 40, running: false)
        session.mark(bar: 3)
        XCTAssertEqual(session.tapBar, 3)
        session.update(time: 8.5 + 0.1, length: 40, running: false)
        session.mark(bar: session.tapBar)
        XCTAssertEqual(session.active?.bars, [3: 8.6])
        session.update(time: 8.6 + 2.2, length: 40, running: false)
        XCTAssertEqual(session.tapBar, 4, "Then the lines go on")
    }

    @MainActor func testAnotherRecordingGoesOnAtTheSameBarAlsoTheFirst() async throws {
        let session = try await along()
        defer { session.disconnect() }
        let first = try XCTUnwrap(session.active).id
        session.update(time: 5, length: 40, running: false)
        session.mark(bar: 0)
        let audio = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        try TestTabs.silence(seconds: 40).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        try await session.addAudio(audio)
        XCTAssertEqual(session.seconds, 0, "A recording that is not matched starts with its intro")
        let second = try XCTUnwrap(session.active).id
        func pick(_ id: UUID) throws { try session.selectForPlayback(XCTUnwrap(session.tracks.first { $0.id == id })) }
        session.update(time: 8, length: 40, running: false)
        session.mark(bar: 0)
        for (track, start) in [(first, 5.0), (second, 8), (first, 5)] {
            try pick(track)
            XCTAssertEqual(session.seconds, start, accuracy: 1e-9)
            XCTAssertEqual(session.clock?.place(at: session.seconds).visit, 0)
        }
        session.seek(7)
        try pick(second)
        XCTAssertEqual(session.seconds, 10, accuracy: 1e-9)
        session.seek(3)
        try pick(first)
        XCTAssertEqual(session.seconds, 0, "Before the music nothing is held")
        session.stopReference()
        session.seek(0)
        try pick(first)
        XCTAssertEqual(session.seconds, 0, "From the start of the score alone one hears the intro")
    }

    @MainActor func testMarksThatNoMusicCouldFollowGiveWayToTheNewest() async throws {
        let session = try await along()
        defer { session.disconnect() }
        session.update(time: 2, length: 40, running: false)
        session.mark(bar: 0)
        session.update(time: 5, length: 40, running: false)
        session.mark(bar: 12)
        XCTAssertEqual(session.active?.bars, [12: 5], "Twelve bars do not pass in three seconds")
        session.update(time: 0.5, length: 40, running: false)
        session.markLoop()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(session.loopStart), 0)
    }

    @MainActor func testNoBarIsShownBeforeTheMusicBegins() async throws {
        let session = try await along()
        defer { session.disconnect() }
        session.update(time: 3.4, length: 40, running: false)
        session.mark(bar: 0)
        XCTAssertEqual(session.highlightedVisit, 0)
        session.seek(0)
        XCTAssertNil(session.highlightedVisit)
        session.seek(3.4)
        XCTAssertEqual(session.highlightedVisit, 0)
    }

    @MainActor func testALoopBeyondTheEndOfARecordingGoesBack() async throws {
        let session = try await along(9)
        defer { session.disconnect() }
        session.mark(bar: 0)
        for time in [4.1, 8.2] { session.update(time: time, length: 9, running: false); session.markLoop() }
        XCTAssertEqual(session.loopEnd, 10)
        for end in [9, 8.9] {
            session.update(time: 8.5, length: 9, running: true)
            session.update(time: end, length: 9, running: false)
            XCTAssertTrue(session.playing)
            XCTAssertEqual(session.seconds, 4)
        }
        session.pause()
        session.update(time: 9, length: 9, running: false)
        XCTAssertFalse(session.playing, "Who has paused stays paused")
    }

    /// An earlier version unfolded these repeats into eight bars. Opening what it had stored ended the app.
    @MainActor func testATabStoredByAnEarlierReadingOpensAndKeepsItsMarks() async throws {
        let signs = ["<Repeat start=\"true\" end=\"false\" count=\"0\"/>", "<Repeat start=\"true\" end=\"false\" count=\"0\"/>",
                     "<Repeat start=\"false\" end=\"true\" count=\"2\"/>", "<Repeat start=\"false\" end=\"true\" count=\"2\"/>", ""]
        var score = try await imported(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", signs: signs)), as: "nested.gp")
        XCTAssertEqual(score.rowSlices?.count, 13)
        score.rowSlices = Array(try XCTUnwrap(score.rowSlices).prefix(8))
        score.tab = TabPart(track: 7, words: 9)
        var track = BackingTrack(name: "Song", source: .youtube("M7lc1UVf-VE"))
        track.bars = [0: 10, 6: 24]
        try BackingStore(score: score).save([track])

        let book = Repertoire(scores: [score])
        defer { book.showLibrary() }
        book.open(score)
        XCTAssertNil(book.error)
        XCTAssertEqual(book.selection?.rowSlices?.count, 13)
        XCTAssertEqual(book.selection?.tab, TabPart(track: 0, words: nil))
        for size in windows { XCTAssertEqual(book.layout(for: size).pages.last?.visibleEnd, 13) }
        // Nobody knows which bar the seventh was. Before the first repeat every reading counts alike.
        XCTAssertEqual(book.backing?.tracks.first?.bars, [0: 10])
        XCTAssertEqual(try BackingStore(score: score).load().first?.bars, [0: 10])
    }

    func testMarksGoWithTheirBarsWhenTheOrderIsReadAnew() {
        var track = BackingTrack(name: "Song", source: .youtube("M7lc1UVf-VE"))
        track.bars = [3: 10, 6: 20, 7: 30, 9: 40]
        track.barOrder = [0, 1, 2, 1, 2, 3, 3, 4, 5]
        XCTAssertEqual(track.bars(in: [0, 1, 2, 1, 2, 3, 0, 1, 2, 1, 2, 3, 4]), [3: 10, 11: 20, 12: 30], "The second time through bar 4 stays the second")
        XCTAssertEqual(track.bars(in: [0, 1, 2]), nil, "Marks whose bars are gone go too")
        track.barOrder = nil
        XCTAssertEqual(track.bars(in: [0, 1, 2, 1, 2, 3, 3, 4]), [3: 10, 6: 20, 7: 30])
    }

    func testOtherAppsAreToldWhichFilesOpenHere() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let types = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]]).flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        for name in TabFile.extensions + ["pdf"] {
            XCTAssertTrue(types.contains(try XCTUnwrap(UTType(filenameExtension: name)).identifier), name)
        }
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, false, "They are handed over as copies")
    }

    /// Files from another app may come before the shelf is read, while one plays, and several at once.
    @MainActor func testFilesFromOtherAppsWaitForTheirTurnAndOpen() async throws {
        let inbox = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let before = try await imported(TestTabs.bass51, as: "before.gp5")
        let names = ["\(UUID()).gp", "\(UUID()).gp5", "\(UUID()).gp"], files = names.map { inbox.appending(path: $0) }
        try TestTabs.song.write(to: files[0]); try TestTabs.bass50.write(to: files[1]); try Data("PK broken".utf8).write(to: files[2])
        let book = Repertoire()
        func settle(_ said: String, _ done: () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(20)
            while !done() { guard ContinuousClock.now < end else { return XCTFail(said) }; book.takeNextFile(); await Task.yield() }
        }
        book.receive(files[0])
        XCTAssertNil(book.selection, "The shelf comes first")
        await book.loadScores()
        try await settle("cold") { book.selection != nil }
        XCTAssertTrue(book.scores.contains { $0.id == before.id }, "The shelf is whole")
        let first = try XCTUnwrap(book.selection)
        XCTAssertNotNil(book.tune)
        try XCTUnwrap(book.backing).togglePlay()

        book.receive(files[1])
        book.receive(files[2])
        try await settle("while playing") { book.selection != nil && book.selection?.id != first.id }
        XCTAssertEqual(book.backing?.playing, false)
        let second = try XCTUnwrap(book.selection)
        try await settle("the damaged one") { book.error != nil }
        XCTAssertEqual(book.selection?.id, second.id, "A file that can not be read leaves the open score alone")
        for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "The copy handed over is not kept twice") }
        XCTAssertTrue(Repertoire.isHandedOver(files[0]))
        XCTAssertFalse(Repertoire.isHandedOver(URL.temporaryDirectory.appending(path: "Inbox/song.gp")), "A folder of that name elsewhere belongs to the player")
        book.showLibrary()
        for score in [first, second] { try await ScoreLibrary.shared.remove(score) }
    }

    /// Two at once, and the same one twice: each becomes a score, as when they are picked one after the other.
    @MainActor func testFilesHandedOverTogetherAllArrive() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = folder.appending(path: "one.gp5"), two = folder.appending(path: "two.gp5")
        for file in [one, two] { try TestTabs.bass51.write(to: file) }
        let book = Repertoire()
        await book.loadScores()
        let before = Set(book.scores.map(\.id))
        for file in [one, two, one] { book.receive(file) }
        let end = ContinuousClock.now + .seconds(20)
        while book.scores.count < before.count + 3 || book.loading { guard ContinuousClock.now < end else { XCTFail("One was lost"); break }; await Task.yield() }
        XCTAssertNil(book.error)
        let arrived = book.scores.filter { !before.contains($0.id) }
        XCTAssertEqual(arrived.count, 3)
        XCTAssertEqual(book.selection?.id, arrived.first?.id, "The last one is open")
        XCTAssertTrue(FileManager.default.fileExists(atPath: one.path), "Files that are not copies of ours stay")
        book.showLibrary()
        for score in arrived { try await ScoreLibrary.shared.remove(score) }
    }

    @MainActor func testAnotherPartKeepsThePlaceAndItsChoiceIsSaved() async throws {
        let score = try await imported(TestTabs.song, as: "song.gp")
        XCTAssertEqual(score.tab, TabPart(track: 0, words: 1))
        let book = Repertoire(scores: [score])
        defer { book.showLibrary() }
        book.open(score)
        let session = try XCTUnwrap(book.backing)
        session.seek(12)
        XCTAssertGreaterThan(book.layout(for: windows[0]).pages[0].tab!.sheet.paper.rows[0].word, 0)
        book.play(TabPart(track: 0, words: nil))
        XCTAssertEqual(book.layout(for: windows[0]).pages[0].tab!.sheet.paper.rows[0].word, 0)
        XCTAssertEqual(session.seconds, 12)
        XCTAssertTrue(book.backing === session)
        let saved = expectation(description: "saved")
        Task {
            do {
                while try await ScoreLibrary.shared.list().first(where: { $0.id == score.id })?.tab?.words != nil { await Task.yield() }
                saved.fulfill()
            } catch { XCTFail(error.localizedDescription) }
        }
        await fulfillment(of: [saved], timeout: 5)
        book.editCurrent()
        XCTAssertNil(book.editor, "The bars of a file are not cut by hand")
    }

    @MainActor func testOnlyTheSoundingNoteChangesWhileThePageStays() async throws {
        let score = try await imported(TestTabs.song, as: "marks.gp")
        let book = Repertoire()
        defer { book.showLibrary() }
        book.open(score)
        var now = ContinuousClock.now
        let clock = try XCTUnwrap(book.backing?.clock), session = BackingSession(score: score, clock: clock) { now }
        defer { session.disconnect() }
        session.restoreScoreTiming()
        let size = windows[0], layout = book.layout(for: size), document = try XCTUnwrap(book.document)
        session.configure(entries: layout.pages.map(\.id), retained: layout.pages.map { $0.id - $0.visibleStart }, responsive: true)
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.frame = CGRect(origin: .zero, size: size)
        let view = SheetScrollView()
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        defer { view.discardSheet(); window.isHidden = true }
        func show() {
            var sheet = SheetView(document: document, page: layout.current, highlightedVisit: session.highlightedVisit, turn: { _ in })
            sheet.reading = TabReading(session: session, clock: clock, rest: session.playing ? nil : session.seconds)
            view.show(sheet)
            view.layoutIfNeeded()
        }
        func marks() -> [CGPoint] {
            func find(_ view: UIView) -> TabMarks? { (view as? TabMarks) ?? view.subviews.lazy.compactMap(find).first }
            return (find(view)?.subviews ?? []).filter { $0.alpha > 0 }.map(\.center)
        }
        let page = try XCTUnwrap(layout.current.tab), place = page.transform(in: size, fraction: layout.current.widthFraction)
        for (visit, part) in [(0, 0.2), (2, 0.0), (2, 0.51), (3, 0.05)] {
            session.seek(clock.starts[visit] + (clock.starts[visit + 1] - clock.starts[visit]) * part)
            show()
            XCTAssertEqual(marks(), page.marks(visit: visit, part: part).map { $0.center.applying(place) })
            XCTAssertFalse(marks().isEmpty)
        }
        XCTAssertEqual(page.marks(visit: 0, part: 0.2).map(\.text), ["강"], "While the bass rests the syllable shows the place")
        XCTAssertEqual(page.marks(visit: 2, part: 0.51).map(\.text), ["5", "앉"])
        let tie = try paper(TestTabs.bass51, width: 390).1.places.filter { $0.visit == 1 }.flatMap(\.marks).filter { !$0.isWord }.suffix(2)
        XCTAssertEqual(tie.map(\.isTied), [false, true], "A tie sounds on and is not plucked again")
        XCTAssertFalse(view.isRunning, "A paused tab costs no frames")
        session.togglePlay()
        show()
        XCTAssertTrue(view.isRunning)
        session.pause()
        show()
        XCTAssertFalse(view.isRunning)
        now = now.advanced(by: .seconds(1))
        SheetView.dismantleUIView(view, coordinator: ())
        XCTAssertTrue(marks().isEmpty)
    }

    @MainActor func testAMarkLeavesNoLineAtItsEdge() throws {
        let (_, paper) = try paper(width: 390)
        let page = TabPage(sheet: TabSheet(paper), rows: 0..<paper.rows.count), size = CGSize(width: 390.37, height: 600)
        let marks = TabMarks(frame: CGRect(origin: .zero, size: size))
        for (visit, part) in [(0, 0.2), (2, 0.0), (3, 0.8)] {
            marks.show(page, fraction: 0.973, visit: visit, part: part, night: false)
            for mark in marks.subviews {
                let bounds = mark.bounds.insetBy(dx: -3, dy: -3)
                let image = UIGraphicsImageRenderer(bounds: bounds, format: { $0.scale = 3; return $0 }(UIGraphicsImageRendererFormat())).image { context in
                    UIColor.white.setFill()
                    context.fill(bounds)
                    mark.layer.render(in: context.cgContext)
                }
                let picture = try XCTUnwrap(image.cgImage), data = try XCTUnwrap(picture.dataProvider?.data as Data?), width = picture.bytesPerRow, pixel = picture.bitsPerPixel / 8
                // Three points outside and the first pixel inside: only paper or the light ground of the mark.
                for y in 0..<picture.height {
                    for x in [Int](picture.width - 10..<picture.width) + [Int](0..<10) { XCTAssertGreaterThan(data[y * width + x * pixel + 1], 200, "\(x) \(y)") }
                }
            }
        }
    }

    @MainActor func testAFileThatCannotBeReadLeavesNothingBehind() async throws {
        let library = SavedScore(title: "x", slices: []).url.deletingLastPathComponent().deletingLastPathComponent()
        // A new device has no library folder yet.
        func stored() -> Int { FileManager.default.subpaths(atPath: library.path)?.count ?? 0 }
        let before = stored()
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).gp")
        try Data("PK broken".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        do { _ = try await ScoreLibrary.shared.importTab(from: url); XCTFail("read") }
        catch { XCTAssertEqual(error.localizedDescription, "이 기타 프로 파일은 손상되었거나 읽을 수 없습니다.") }
        XCTAssertEqual(stored(), before)
    }
}
