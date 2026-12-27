import XCTest
import UIKit
@testable import TabTurn

@MainActor
final class ScoreTimingTests: XCTestCase {
    private func importScore() async throws -> SavedScore {
        let score = try await arrangedScore(.horizon)
        addTeardownBlock {
            await BackingSession.forgetLastTrack(for: score.id)
        }
        return score
    }

    func testTurnsSurviveDeletingTheVideoAndOpeningOnlyTheScore() async throws {
        let score = try await importScore()
        let old = UserDefaults.standard.object(forKey: YouTubeConsent.key)
        defer { UserDefaults.standard.set(old, forKey: YouTubeConsent.key) }
        UserDefaults.standard.set(true, forKey: YouTubeConsent.key)
        let player = BackingSession(score: score)
        try player.addVideo("https://youtu.be/M7lc1UVf-VE", title: "Reference")
        let video = try XCTUnwrap(player.video)
        video.receive(["revision": 0, "time": 0.0, "length": 195.0, "state": -1])
        player.configure(entries: [0, 2, 4, 6], retained: [0, 0, 1, 1], responsive: true)
        player.update(time: 18.0, length: 195, running: true)
        player.recordNextTurn(pageCount: 4, wide: false)
        XCTAssertEqual(player.page, 1)
        try player.remove(XCTUnwrap(player.tracks.first))
        player.disconnect()
        UserDefaults.standard.set(false, forKey: YouTubeConsent.key)
        let book = Repertoire()
        book.open(score)
        defer { book.showLibrary() }
        let session = try XCTUnwrap(book.backing)
        XCTAssertNil(session.video)
        XCTAssertNil(session.audioIdentity)
        XCTAssertFalse(session.playing)
        XCTAssertTrue(session.tracks.isEmpty)
        let saved = try XCTUnwrap(session.active)
        XCTAssertNil(saved.videoID)
        XCTAssertEqual(saved.rowTiming?.times, [2: 18])
        session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
        session.seek(7.9)
        XCTAssertEqual(session.page, 0)
        session.seek(8)
        XCTAssertEqual(session.page, 1)
        session.seek(18)
        XCTAssertEqual(session.page, 2)
        session.seek(140)
        XCTAssertEqual(session.page, 2)
        XCTAssertNil(session.video)
    }

    func testOpeningOldScorePrefersLastRecordedTakeWithoutStartingMedia() async throws {
        let score = try await importScore()
        var first = BackingTrack(name: "First", source: .youtube("M7lc1UVf-VE"))
        var second = BackingTrack(name: "Second", source: .audio("wav"))
        var rows = RowTiming(score: score)
        try rows.mark(visit: 1, at: 9)
        first.rowTiming = rows
        try rows.mark(visit: 1, at: 12)
        second.rowTiming = rows
        let store = BackingStore(score: score)
        try store.save([first, second])
        let index = store.folder.appending(path: "backings.json")
        let before = try Data(contentsOf: index)
        UserDefaults.standard.set(second.id.uuidString, forKey: "lastBacking.\(score.id)")
        let book = Repertoire()
        book.open(score)
        defer { book.showLibrary() }
        let session = try XCTUnwrap(book.backing)
        XCTAssertNil(session.video)
        XCTAssertNil(session.audioIdentity)
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.active?.rowTiming?.times, [1: 12])
        XCTAssertEqual(try Data(contentsOf: index), before)
    }

    func testEveryMillisecondCountsWhereNoPlayerIs() async throws {
        let score = try await importScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        defer { session.disconnect() }
        try session.useScoreClock()
        session.configure(entries: [0, 2, 4, 6], retained: [0, 0, 1, 1], responsive: true)
        session.togglePlay()
        now = now.advanced(by: .milliseconds(4049))
        session.tick()
        now = now.advanced(by: .microseconds(1500))
        session.recordNextTurn(pageCount: 4, wide: false)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [2: 4.1])
        session.pause()

        session.rewind()
        session.togglePlay()
        now = now.advanced(by: .milliseconds(4099))
        session.tick()
        XCTAssertEqual(session.page, 0)
        now = now.advanced(by: .milliseconds(1))
        session.pause()
        XCTAssertEqual(session.page, 1, "It rests on the screen that has just begun")
    }

    func testScoreClockNeedsNoMediaAndCanRecordPastItsFirstProjection() async throws {
        let score = try await importScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        defer { session.disconnect() }
        try session.useScoreClock()
        session.configure(entries: [0, 2, 4, 6], retained: [0, 0, 1, 1], responsive: true)
        session.togglePlay()
        now = now.advanced(by: .seconds(2))
        session.tick()
        session.turn(to: 1, wide: false)
        session.turn(to: 0, wide: false)
        XCTAssertNil(try session.store.loadTiming())
        session.recordNextTurn(pageCount: 4, wide: false)
        XCTAssertEqual(session.page, 1)
        now = now.advanced(by: .seconds(120))
        session.tick()
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.page, 1)
        session.recordNextTurn(pageCount: 4, wide: false)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [2: 2, 4: 122])
        XCTAssertTrue(try session.store.load().isEmpty)
        session.pause()
        session.rewind()
        XCTAssertTrue(session.followingSaved)
        session.seek(3)
        XCTAssertFalse(session.canRecordNextTurn(pageCount: 4))
        session.recordNextTurn(pageCount: 4, wide: false)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [2: 2, 4: 122])
        session.rewind()
        session.togglePlay()
        now = now.advanced(by: .seconds(2))
        session.tick()
        XCTAssertEqual(session.page, 1)
        session.pause()
        now = now.advanced(by: .seconds(100))
        session.tick()
        XCTAssertEqual(session.seconds, 2)
        session.resumeMarking()
        try session.useScoreClock(keepPosition: true)
        XCTAssertTrue(session.followingSaved)
        session.seek(122)
        XCTAssertEqual(session.page, 2, "같은 악보의 기록 화면에서 재생으로 바꿔도 현재 배치를 유지합니다.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.store.folder.appending(path: "backings.json").path))
    }

    func testSlowerCopyKeepsTheRepeatAndEditingTheCopyCannotAffectOriginal() async throws {
        let score = try await importScore()
        let session = BackingSession(score: score)
        try session.useScoreClock(method: .line)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 1], responsive: true)
        session.update(time: 6, length: 0, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        session.disconnect()
        let before = try Data(contentsOf: session.store.timingURL)
        let ref = BackingTrack(name: "Guide", source: .youtube("M7lc1UVf-VE"))
        try session.store.save([ref])
        let copy = try await ScoreLibrary.shared.practiceCopy(of: score, using: session.scoreTiming, rate: 0.75)
        addTeardownBlock { try await ScoreLibrary.shared.remove(copy) }
        XCTAssertNotEqual(copy.id, score.id)
        XCTAssertEqual(copy.arrangement, score.arrangement)
        XCTAssertEqual(copy.arrangement?.lines[11].bars, score.arrangement?.lines[11].bars)
        XCTAssertEqual(try Data(contentsOf: score.url), try Data(contentsOf: copy.url))
        var now = ContinuousClock.now
        let player = BackingSession(score: copy, now: { now })
        defer { player.disconnect() }
        player.restoreScoreTiming()
        XCTAssertTrue(player.tracks.isEmpty)
        XCTAssertTrue(player.scoreOnly)
        XCTAssertEqual(player.rate, 0.75)
        player.configure(entries: [0, 1, 2], retained: [0, 0, 0], responsive: true)
        player.togglePlay()
        now = now.advanced(by: .milliseconds(7990))
        player.tick()
        XCTAssertEqual(player.page, 0)
        now = now.advanced(by: .milliseconds(10))
        player.tick()
        XCTAssertEqual(player.page, 1)
        player.pause()
        var draft = try XCTUnwrap(player.active)
        try draft.rowTiming?.mark(visit: 1, at: 9)
        try player.saveEdits(draft)
        XCTAssertEqual(try player.store.loadTiming()?.rows?.times, [1: 9])
        XCTAssertEqual(try player.store.loadTiming()?.practiceRate, 0.75)
        XCTAssertEqual(try Data(contentsOf: session.store.timingURL), before)
        let clean = try await ScoreLibrary.shared.practiceCopy(of: score, using: nil, rate: 1)
        addTeardownBlock { try await ScoreLibrary.shared.remove(clean) }
        XCTAssertNil(try BackingStore(score: clean).loadTiming())
        let labels = await ScoreLibrary.shared.backingLabels(for: [score, copy, clean])
        XCTAssertEqual(labels[score.id], "넘김 기록 · YouTube")
        XCTAssertEqual(labels[copy.id], "넘김 기록")
        XCTAssertNil(labels[clean.id])
        XCTAssertTrue(try BackingStore(score: clean).load().isEmpty)
    }

    func testStaleWindowsCannotOverwriteAnotherTakeAndAResetStaysEmpty() async throws {
        let score = try await importScore()
        let store = BackingStore(score: score)
        var original = BackingTrack(name: "Guide", source: .youtube("M7lc1UVf-VE"))
        var timing = RowTiming(score: score)
        try timing.mark(visit: 1, at: 9)
        original.rowTiming = timing
        try store.save([original])
        let a = BackingSession(score: score)
        let b = BackingSession(score: score)
        defer { a.disconnect(); b.disconnect() }
        try a.useScoreClock()
        try b.useScoreClock()
        var first = try XCTUnwrap(a.active)
        var other = try XCTUnwrap(b.active)
        first.rowTiming?.reset()
        try a.saveEdits(first)
        try other.rowTiming?.mark(visit: 1, at: 11)
        XCTAssertThrowsError(try b.saveEdits(other))
        let reopened = BackingSession(score: score)
        XCTAssertFalse(reopened.hasScoreTiming)
        XCTAssertTrue(try XCTUnwrap(store.loadTiming()?.rows?.times).isEmpty)
        XCTAssertEqual(try store.load(), [original])
        try reopened.useScoreClock()
        XCTAssertFalse(reopened.active?.hasRecordedTiming == true)
        reopened.disconnect()
        XCTAssertFalse(reopened.hasScoreTiming)
    }

    func testReferencesAreOptionalAndCannotLeakOrReplaceTheScoreTimeline() async throws {
        let score = try await importScore()
        let old = UserDefaults.standard.object(forKey: YouTubeConsent.key)
        defer { UserDefaults.standard.set(old, forKey: YouTubeConsent.key) }
        UserDefaults.standard.set(true, forKey: YouTubeConsent.key)
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.useScoreClock(method: .firstLine)
        session.configure(entries: [0, 1, 2], retained: [0, 0, 0], responsive: true)
        session.update(time: 8, length: 0, running: true)
        session.finishFirstLine()
        session.pause()
        let bytes = try Data(contentsOf: session.store.timingURL)
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        for secret in ["M7lc1UVf-VE", "youtube", "Private label", "audio", "videoID", "sourceURL"] {
            XCTAssertFalse(text.contains(secret))
        }
        session.seek(11)
        try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "Private label")
        XCTAssertNotNil(session.video)
        XCTAssertEqual(session.seconds, 11)
        XCTAssertEqual(session.active?.rowTiming?.time(for: 1), 8)
        let player = try XCTUnwrap(session.video)
        session.stopReference()
        XCTAssertTrue(session.scoreOnly)
        XCTAssertNil(session.video)
        XCTAssertEqual(session.seconds, 11)
        player.receive(["revision": 0, "time": 40.0, "length": 100.0, "state": 1])
        XCTAssertEqual(session.seconds, 11)
        XCTAssertEqual(try Data(contentsOf: session.store.timingURL), bytes)
        let reference = try XCTUnwrap(session.store.load().first)
        XCTAssertFalse(reference.hasRecordedTiming)
        try session.remove(reference)
        XCTAssertEqual(try Data(contentsOf: session.store.timingURL), bytes)
        // Even a broken media index must not make the score unusable.
        try Data([0xff]).write(to: session.store.folder.appending(path: "backings.json"))
        let restored = BackingSession(score: score)
        restored.restoreScoreTiming()
        XCTAssertTrue(restored.loadFailed)
        XCTAssertTrue(restored.scoreOnly)
        XCTAssertEqual(restored.active?.rowTiming?.time(for: 1), 8)
        restored.disconnect()
    }

    func testBrokenTimingCannotBeOverwrittenByAutomaticMigrationOrRecording() async throws {
        let score = try await importScore()
        let store = BackingStore(score: score)
        var track = BackingTrack(name: "Old", source: .youtube("M7lc1UVf-VE"))
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 6)
        track.rowTiming = timing
        try store.save([track])
        let data = Data("preserve".utf8)
        try data.write(to: store.timingURL)
        let session = BackingSession(score: score)
        XCTAssertTrue(session.timingLoadFailed)
        XCTAssertThrowsError(try session.useScoreClock())
        XCTAssertEqual(try Data(contentsOf: store.timingURL), data)
        XCTAssertEqual(try store.load(), [track])
    }

    func testOpeningSamePDFOnAnotherDeviceNeedsNoLinkAndPreservesItsDisplaySize() async throws {
        let source = try scorePDF()
        let iphone = try await ScoreLibrary.shared.importPDF(from: source)
        addTeardownBlock { try await ScoreLibrary.shared.remove(iphone) }
        let ipad = try await ScoreLibrary.shared.importPDF(from: source)
        addTeardownBlock { try await ScoreLibrary.shared.remove(ipad) }
        let phone = BackingSession(score: iphone)
        defer { phone.disconnect() }
        try phone.useScoreClock(method: .line)
        phone.configure(entries: [0, 1, 2, 3, 4], retained: [0, 0, 0, 0, 0], responsive: true)
        for t in [4.0, 9.0, 15.0, 24.0] {
            phone.update(time: t, length: 0, running: true)
            phone.recordNextTurn(pageCount: 5, wide: false)
        }
        XCTAssertNil(try BackingStore(score: ipad).loadTiming())
        // An independent import must be checked against the same source bytes.
        // The device owns its own viewport and never needs the other player's media.
        let old = UserDefaults.standard.data(forKey: "display.\(ipad.id)")
        defer { UserDefaults.standard.set(old, forKey: "display.\(ipad.id)") }
        var display = ScoreDisplay()
        display.options.rowLimit = 3
        display.store(ipad.id)
        let sourceKey = try await ScoreLibrary.shared.turnKey(for: iphone)
        let targetKey = try await ScoreLibrary.shared.turnKey(for: ipad)
        XCTAssertEqual(sourceKey, targetKey)
        let original = try XCTUnwrap(phone.scoreTiming)
        let payload = try await ScoreLibrary.shared.packet(for: iphone, matching: original.revision)
        let remote = try SharedTurns.unpack(payload, key: targetKey)
        XCTAssertEqual(TurnSyncDecision.compare(local: nil, remote: remote.timing), .receive)
        _ = try await ScoreLibrary.shared.receive(remote, for: ipad, replacing: nil)
        XCTAssertEqual(TurnSyncDecision.compare(local: try BackingStore(score: ipad).loadTiming(),
                                                remote: remote.timing), .unchanged)
        let reader = Repertoire()
        reader.open(ipad)
        defer { reader.showLibrary() }
        let player = try XCTUnwrap(reader.backing)
        XCTAssertEqual(reader.display.options.rowLimit, 3)
        XCTAssertTrue(player.scoreOnly)
        XCTAssertEqual(player.active?.rowTiming?.times, [1: 4, 2: 9, 3: 15, 4: 24])
        XCTAssertNil(player.video)
        XCTAssertNil(player.audioIdentity)
        XCTAssertFalse(player.playing)
        player.configure(entries: [0, 3, 5], retained: [0, 0, 1], responsive: true)
        player.update(time: 9, length: 0, running: true)
        XCTAssertEqual(player.page, 0)
        XCTAssertEqual(player.nextTurnProgress?.secondsLeft, 6)
        player.update(time: 15, length: 0, running: true)
        XCTAssertEqual(player.page, 1)
        XCTAssertNil(player.nextTurnProgress)
    }

    func testReaderToolsHaveDistinctAvailableSymbolsAndVisibleNames() throws {
        let tools = ReaderTool.allCases
        XCTAssertEqual(Set(tools.map(\.symbol)).count, tools.count)
        XCTAssertEqual(Set(tools.map(\.caption)).count, tools.count)
        for item in tools {
            XCTAssertNotNil(UIImage(systemName: item.symbol), item.symbol)
            XCTAssertFalse(item.caption.isEmpty)
        }
    }

    func testScoreClockAndSyncDropLongVideoDurationWithoutLosingTheLastTap() throws {
        let score = SavedScore(title: "Four lines", slices: (1...4).map { ScoreSlice(page: $0) })
        var rows = RowTiming(score: score)
        try rows.mark(visit: 1, at: 5.4)
        try rows.mark(visit: 2, at: 10.9)
        try rows.mark(visit: 3, at: 17.6, endingAt: 1344)
        let reference = BackingTrack(name: "Reference", source: .youtube("M7lc1UVf-VE"), rowTiming: rows, method: .screen)
        let modern = ScoreTiming(reference)
        XCTAssertNil(modern.rows?.endTime)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(modern)) as? [String: Any])
        var oldRows = try XCTUnwrap(object["rows"] as? [String: Any])
        oldRows["endTime"] = 1344
        object["rows"] = oldRows
        let old = try JSONDecoder().decode(ScoreTiming.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.rows?.endTime, 1344)
        let key = TurnKey(digest: String(repeating: "e", count: 64))
        let packet = try SharedTurns(key: key, score: score, timing: old).packed()
        let remote = try SharedTurns.unpack(packet, key: key)
        XCTAssertNil(remote.timing.rows?.endTime)
        for saved in [modern, old, remote.timing] {
            let session = BackingSession(score: score)
            defer { session.disconnect() }
            let standalone = saved.standalone(for: score)
            XCTAssertNil(standalone.rowTiming?.endTime)
            XCTAssertEqual(standalone.rowTiming?.times, rows.times)
            try session.select(standalone)
            session.configure(entries: [0], retained: [0], responsive: true)
            XCTAssertEqual(session.clockLength, 17.6 * 4 / 3, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(session.screenTiming).end, session.clockLength)
            session.update(time: 5.4, length: 0, running: true)
            XCTAssertNil(session.nextTurnProgress)
            session.configure(entries: [0, 2, 3], retained: [0, 1, 1], responsive: true)
            XCTAssertEqual(try XCTUnwrap(session.nextTurnProgress).secondsLeft, 5.5, accuracy: 0.001)
            session.update(time: 17.6, length: 0, running: true)
            XCTAssertEqual(session.page, 2)
            XCTAssertNil(session.nextTurnProgress)
        }
        XCTAssertEqual(old.rows?.endTime, 1344, "The original version 11 file remains untouched.")
    }

    func testFinishedScreenCanSplitOnAnotherDeviceButAnIncompleteTakeNeverGrows() throws {
        let score = SavedScore(title: "Two per page", slices: (1...6).map { ScoreSlice(page: $0) })
        var rows = RowTiming(score: score)
        try rows.mark(visit: 2, at: 10)
        try rows.mark(visit: 4, at: 20)
        XCTAssertNil(PlaybackTimeline(rows.withoutReferenceEnd).time(for: 5))
        for mediaEnd in [nil, 1344.0] {
            var complete = rows
            try complete.mark(visit: 4, at: 20, endingAt: mediaEnd, enteringLastScreen: true)
            let old = complete.withoutReferenceEnd
            XCTAssertNil(old.endTime)
            let restored = try RowTiming(marks: RowTiming.Marks(complete), score: score)
            let reloaded = try JSONDecoder().decode(RowTiming.self, from: JSONEncoder().encode(restored))
            for state in [old, restored, reloaded] {
                XCTAssertEqual(PlaybackTimeline(state).time(for: 5), 25)
                XCTAssertEqual(PlaybackTimeline(state).estimatedEnd, 30)
                var undone = state
                undone.removeLast()
                XCTAssertNil(PlaybackTimeline(undone).time(for: 3))
                undone.reset()
                XCTAssertNil(undone.tailOnLastScreen)
            }
        }
    }

    func testFirstLineModeKeepsTheOnlyMarkOnAMultiLineLastScreen() throws {
        let score = SavedScore(title: "Three lines", slices: (1...3).map { ScoreSlice(page: $0) })
        var rows = RowTiming(score: score)
        try rows.mark(visit: 1, at: 10, enteringLastScreen: true)
        var track = BackingTrack(name: score.title, source: .score, rowTiming: rows, method: .screen)
        let setup = TimingSetup(score: score, duration: 0)
        try setup.choose(.firstLine, for: &track)

        let data = try JSONEncoder().encode(ScoreTiming(track))
        let saved = try JSONDecoder().decode(ScoreTiming.self, from: data)
        let restored = try XCTUnwrap(saved.rows)
        let shared = try RowTiming(marks: RowTiming.Marks(restored), score: score)
        XCTAssertEqual(shared.time(for: 1), 10)
        XCTAssertEqual(PlaybackTimeline(shared).time(for: 2), 20)
    }

    func testCompletedLastScreenStillRequiresAMeasuredTime() throws {
        let score = SavedScore(title: "Empty", slices: (1...3).map { ScoreSlice(page: $0) })
        let encoded = try JSONEncoder().encode(RowTiming(score: score))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["tailOnLastScreen"] = true
        let damaged = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(RowTiming.self, from: damaged))
    }

    func testTurnBarUsesTheDisplayedRowsSpeedAndRealBoundaries() throws {
        let score = SavedScore(title: "Bar", slices: (1...7).map { ScoreSlice(page: $0) })
        var timing = RowTiming(score: score)
        try timing.mark(visit: 1, at: 4)
        try timing.mark(visit: 2, at: 9)
        try timing.mark(visit: 3, at: 15)
        try timing.mark(visit: 4, at: 22)
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "Bar", source: .score, rowTiming: timing, method: .line))
        session.configure(entries: Array(0..<7), retained: Array(repeating: 0, count: 7), responsive: true)
        XCTAssertNil(session.nextTurnProgress)
        session.update(time: 2, length: 0, running: true)
        var bar = try XCTUnwrap(session.nextTurnProgress)
        XCTAssertEqual(bar.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(bar.secondsLeft, 2)
        session.configure(entries: [0, 3, 5], retained: [0, 1, 1], responsive: true)
        bar = try XCTUnwrap(session.nextTurnProgress)
        XCTAssertEqual(bar.fraction, 2.0 / 15, accuracy: 0.0001)
        XCTAssertEqual(bar.secondsLeft, 13)
        session.changeRate(0.5)
        XCTAssertEqual(session.nextTurnProgress?.secondsLeft, 26)
        session.update(time: 15, length: 0, running: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertNil(session.nextTurnProgress, "An estimate for the tail is not a scheduled turn")
        session.configure(entries: [0, 2, 4, 6], retained: [0, 1, 1, 1], responsive: true)
        XCTAssertEqual(session.nextTurnProgress?.secondsLeft, 14)
        session.turn(to: 0, wide: false)
        XCTAssertNil(session.nextTurnProgress, "A manual browse has no applicable countdown")
        session.seek(9)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.nextTurnProgress?.fraction, 0)
        session.markLoop()
        session.seek(16)
        session.markLoop()
        session.seek(11)
        XCTAssertNil(session.nextTurnProgress)
        session.clearLoop()
        session.pause()
        XCTAssertNil(session.nextTurnProgress)
    }

    func testTurnBarMatchesEarlyTurnsIntroLastScreenAndLegacy() throws {
        let score = SavedScore(title: "Intro", slices: (1...5).map { ScoreSlice(page: $0) })
        var rows = RowTiming(score: score)
        try rows.setFirstLine(start: 5, end: 10, score: score)
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "Intro", source: .score, lead: 1, rowTiming: rows, method: .firstLine))
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 3, length: 0, running: true)
        XCTAssertEqual(session.nextTurnProgress?.secondsLeft, 11)
        session.update(time: 14, length: 0, running: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.nextTurnProgress?.fraction, 0)
        session.update(time: 26, length: 0, running: true)
        XCTAssertNil(session.nextTurnProgress)
        try session.select(BackingTrack(name: "Older", source: .score, cues: [7, 10],
                                        order: score.slices.map(\.id), lead: 1))
        session.update(time: 2, length: 0, running: true)
        XCTAssertEqual(session.nextTurnProgress?.secondsLeft, 4)
        session.update(time: 6, length: 0, running: true)
        XCTAssertEqual(session.nextTurnProgress?.secondsLeft, 3)
        session.update(time: 10, length: 0, running: true)
        XCTAssertNil(session.nextTurnProgress)
    }

    /// A repeatable playback workload. Report the observed time without imposing a machine-specific limit.
    func testLongPiecePlaybackSamples() throws {
        let n = 768
        let score = SavedScore(title: "Benchmark", slices: (1...n).map { ScoreSlice(page: $0) })
        var rows = RowTiming(score: score)
        for i in stride(from: 2, to: n, by: 2) { try rows.mark(visit: i, at: Double(i) * 3) }
        let player = BackingSession(score: score)
        try player.select(BackingTrack(name: "Timing", source: .youtube("M7lc1UVf-VE"),
                                      rowTiming: rows, mediaDuration: 2600, method: .screen))
        player.configure(entries: Array(0..<n), retained: Array(repeating: 0, count: n), responsive: true)
        defer { player.disconnect() }
        for pass in 0..<3 {
            let start = ContinuousClock.now
            var sum = 0
            for i in 0..<1_000 {
                player.update(time: Double(i) * 0.05, length: 2600, running: true)
                sum += player.page + Int(player.seekLimit)
            }
            let elapsed = start.duration(to: .now)
            print("Segno clock samples", pass, elapsed, sum)
            XCTAssertEqual(sum, 2_600_000 + (0..<1_000).reduce(0) { $0 + $1 / 60 })
            XCTAssertEqual(player.page, 16)
        }
    }
}
