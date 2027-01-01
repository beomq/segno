import WebKit
import XCTest
@testable import TabTurn

@MainActor
final class BackingTests: XCTestCase {
    // Existing guide formats still decode even though there is no button to generate one.
    private func loadGuide(_ session: BackingSession, basis: AutomaticTiming.Basis) throws {
        var track = try XCTUnwrap(session.active)
        try TimingSetup(score: session.score, duration: session.duration)
            .apply(basis, start: session.seconds, to: &track)
        try session.save(track)
    }

    private func switchToScreen(_ session: BackingSession) throws {
        var track = try XCTUnwrap(session.active)
        try TimingSetup(score: session.score, duration: session.duration).choose(.screen, for: &track)
        try session.saveEdits(track)
    }

    func testLineTapsMoveTheMarkerThenOnlyTurnWhenLeavingThisScreen() throws {
        var score = try timingScore()
        for (i, count) in [4, 5, 4, 3, 5, 4].enumerated() { score.slices[i].estimatedMeasures = count }
        let session = BackingSession(score: score)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: score.id) }
        let track = BackingTrack(name: "각 줄", source: .youtube("M7lc1UVf-VE"), method: .line)
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 1], responsive: true)
        XCTAssertEqual(session.highlightedVisit, 0)
        session.update(time: 8, length: 70, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.highlightedVisit, 1)
        XCTAssertEqual(session.recordedTime, 8)
        XCTAssertEqual(session.screenTiming?.duration, 18)
        XCTAssertEqual(session.screenTiming?.remaining(at: 8), 10)
        XCTAssertEqual(session.screenTiming?.scoreEnd, 50)
        XCTAssertEqual(session.screenTiming?.waitingForTap, true)
        XCTAssertEqual(session.screenTiming?.remaining(at: 8, rate: 0.5), 20)
        XCTAssertEqual(session.screenTiming?.secondsPerBar, 2)
        XCTAssertFalse(session.canRecordNextTurn(pageCount: 3))
        session.update(time: 18, length: 70, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 2)
        session.configure(entries: Array(0..<6), retained: Array(repeating: 0, count: 6), responsive: true)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.screenTiming?.duration, 8)
        XCTAssertEqual(session.screenTiming?.remaining(at: 20), 6)
        session.update(time: 27.2, length: 70, running: true)
        session.recordNextTurn(pageCount: 6, wide: true)
        XCTAssertEqual(session.page, 3)
        session.rewind()
        session.configure(entries: [0, 2, 4], retained: [0, 0, 1], responsive: true)
        session.seek(12)
        XCTAssertEqual(session.highlightedVisit, 1)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.screenTiming?.estimated, false)
        session.seek(18)
        XCTAssertEqual(session.page, 1)
        session.seek(60)
        XCTAssertEqual(session.highlightedVisit, 3)
        XCTAssertEqual(session.page, 1)
        let saved = try XCTUnwrap(session.store.loadTiming()).standalone(for: score)
        XCTAssertEqual(saved.method, .line)
        XCTAssertEqual(saved.rowTiming?.times, [1: 8, 2: 18, 3: 27.2])
        XCTAssertNil(saved.rowTiming?.guide)
    }

    func testLineModeRecordsEvenOnASingleScreenAndStopsOnLastVisit() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "큰 화면", source: .youtube("M7lc1UVf-VE"), method: .line))
        session.configure(entries: [0], retained: [0], responsive: true)
        XCTAssertFalse(session.canRecordNextTurn(pageCount: 1))
        for i in 1...5 {
            session.update(time: Double(i * 3), length: 18, running: true)
            XCTAssertTrue(session.canRecordNextTurn(pageCount: 1))
            session.recordNextTurn(pageCount: 1, wide: false)
            XCTAssertEqual(session.highlightedVisit, i)
            XCTAssertEqual(session.page, 0)
        }
        session.update(time: 16, length: 18, running: true)
        XCTAssertFalse(session.hasNextMark(pageCount: 1))
        session.recordNextTurn(pageCount: 1, wide: false)
        XCTAssertEqual(session.active?.rowTiming?.times.count, 5)
        XCTAssertNil(session.screenTiming?.secondsPerBar)
        session.rewind()
        session.seek(9)
        XCTAssertEqual(session.highlightedVisit, 3)
        session.configure(entries: [0, 3], retained: [0, 1], responsive: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.screenTiming?.duration, 9)
    }

    func testMeasuredFirstLineBeatsPrintedTempoAndReflowsIncludingLeadAndRepeats() throws {
        var score = try timingScore()
        score.arrangement = .horizon
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        let track = BackingTrack(name: "느리게", source: .youtube("M7lc1UVf-VE"), method: .firstLine)
        try session.select(track)
        session.configure(entries: [0, 2, 4, 6, 8, 10, 12], retained: [0, 1, 1, 1, 1, 1, 1], responsive: true)
        session.update(time: 7.9, length: 210, running: true)
        XCTAssertNil(session.screenTiming)
        XCTAssertTrue(session.needsFirstLine)
        session.update(time: 8, length: 210, running: true)
        session.finishFirstLine()
        XCTAssertEqual(session.screenTiming?.duration, 18)
        XCTAssertEqual(session.screenTiming?.remaining(at: 8), 10)
        XCTAssertEqual(session.screenTiming?.secondsPerBar, 2)
        XCTAssertEqual(session.screenTiming?.scoreEnd, Double(BeatMap(song: .horizon).end) / 2)
        XCTAssertEqual(session.page, 0)
        session.update(time: 18, length: 210, running: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.screenTiming?.duration, 16)
        session.configure(entries: Array(score.arrangement!.lines.indices),
                          retained: score.arrangement!.lines.map { _ in 0 }, responsive: true)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.screenTiming?.duration, 8)
        session.seek(90)
        XCTAssertEqual(session.page, 11)
        XCTAssertEqual(session.screenTiming?.start, 90)
        XCTAssertEqual(session.screenTiming?.duration, 8)
        session.seek(106)
        XCTAssertEqual(session.page, 13)
        XCTAssertEqual(session.screenTiming?.duration, 6)
        XCTAssertEqual(session.active?.rowTiming?.times, [:])
    }

    /// A visit can be on two screens if the previous line is retained. Each second
    /// still belongs to one screen. Check both the page at a boundary and the
    /// sum of all visible intervals against independently constructed row lengths.
    func testScreenTimesPartitionTheSamePerformanceAcrossPhoneAndDuoLayouts() throws {
        let sizes = [CGSize(width: 390, height: 660), CGSize(width: 390, height: 250),
                     CGSize(width: 760, height: 210), CGSize(width: 670, height: 950),
                     CGSize(width: 950, height: 670)]
        var score = try timingScore()
        let song = Song.horizon
        score.arrangement = song
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        for method in [RecordingMethod.screen, .line, .firstLine] {
            var track = BackingTrack(name: "화면별 길이", source: .youtube("M7lc1UVf-VE"), method: method)
            var timing = RowTiming(score: score)
            var times = [method == .firstLine ? 2.0 : 0.0]
            for (visit, row) in song.lines.enumerated() {
                let length = method == .firstLine
                    ? Double(row.bars.count) * 2 + (row.bars.contains(55) ? 0.5 : 0)
                    : Double(6 + visit % 5)
                times.append(times[visit] + length)
            }
            let end = try XCTUnwrap(times.last)
            if method == .firstLine {
                try timing.setFirstLine(start: times[0], end: times[1], score: score)
            } else {
                for visit in song.lines.indices.dropFirst() {
                    try timing.mark(visit: visit, at: times[visit],
                                    endingAt: visit == song.lines.count - 1 ? end : nil)
                }
            }
            track.rowTiming = timing
            track.mediaDuration = end
            try session.select(track)
            for size in sizes {
                for limit in [0, 1, 2, 4, 6] {
                    for carry in 0...2 {
                        let pages = ReadingLayout.responsive(song: song, rows: [], size: size,
                            options: LayoutOptions(rowLimit: limit, overlap: carry), position: 0).pages
                        session.configure(entries: pages.map(\.id),
                                          retained: pages.map { $0.id - $0.visibleStart }, responsive: true)
                        var sum = 0.0
                        for (i, page) in pages.enumerated() {
                            let start = times[page.id]
                            let expected = times[page.visibleEnd] - start
                            let note = "\(method) \(size) limit=\(limit) carry=\(carry) page=\(i)"
                            session.update(time: start, length: end, running: true)
                            XCTAssertEqual(session.page, i, note)
                            let screen = try XCTUnwrap(session.screenTiming, note)
                            XCTAssertEqual(screen.start, start, accuracy: 0.001, note)
                            XCTAssertEqual(screen.duration, expected, accuracy: 0.001, note)
                            XCTAssertEqual(screen.remaining(at: start + 1, rate: 0.5),
                                           2 * (expected - 1), accuracy: 0.001, note)
                            sum += screen.duration
                            session.update(time: times[page.visibleEnd] - 0.01, length: end, running: true)
                            XCTAssertEqual(session.page, i, note)
                        }
                        XCTAssertEqual(sum, end - times[0], accuracy: 0.001)
                        XCTAssertEqual(session.active?.rowTiming, timing)
                    }
                }
            }
        }
    }

    func testChangingMethodsKeepsRealTapsAndDoesNotPersistUnsavedChoices() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "선택", source: .youtube("M7lc1UVf-VE"), method: .firstLine))
        session.configure(entries: [0, 1, 2], retained: [0, 0, 0], responsive: true)
        session.update(time: 6, length: 60, running: true)
        session.finishFirstLine()
        let setup = TimingSetup(score: score, duration: 60)
        var draft = try XCTUnwrap(session.active)
        try setup.choose(.line, for: &draft)
        XCTAssertEqual(session.method, .firstLine)
        XCTAssertEqual(try session.store.loadTiming()?.method, .firstLine)
        XCTAssertNil(draft.rowTiming?.guide)
        XCTAssertEqual(draft.rowTiming?.times, [1: 6])
        try session.saveEdits(draft)
        XCTAssertEqual(session.method, .line)
        XCTAssertEqual(session.seconds, 0)
        session.seek(31)
        XCTAssertEqual(session.page, 1)
        try setup.choose(.firstLine, for: &draft)
        try session.saveEdits(draft)
        session.seek(13)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.active?.rowTiming?.time(for: 1), 6)
    }

    func testIntroIsKeptWhenSwitchingToManualAndBackAcrossRelaunch() throws {
        let score = try timingScore()
        let setup = TimingSetup(score: score, duration: 70)
        var timing = RowTiming(score: score)
        try timing.setFirstLine(start: 2, end: 10, score: score)
        var track = BackingTrack(name: "전주가 있는 곡", source: .youtube("M7lc1UVf-VE"))
        track.rowTiming = timing
        try setup.choose(.line, for: &track)
        track = try JSONDecoder().decode(BackingTrack.self, from: JSONEncoder().encode(track))
        XCTAssertEqual(track.rowTiming?.start, 2)
        XCTAssertEqual(track.rowTiming?.time(for: 1), 10)
        XCTAssertThrowsError(try track.rowTiming?.mark(visit: 1, at: 1.5))
        XCTAssertNil(PlaybackTimeline(track.rowTiming).time(for: 2))
        XCTAssertEqual(PlaybackTimeline(track.rowTiming).estimatedEnd, 50)
        var discarded = try XCTUnwrap(track.rowTiming)
        discarded.removeLast()
        XCTAssertEqual(discarded.start, 0)
        try setup.choose(.firstLine, for: &track)
        XCTAssertEqual(track.rowTiming?.guide?.start, 2)
        XCTAssertEqual(PlaybackTimeline(track.rowTiming).time(for: 2), 18)
    }

    func testSongEstimateExcludesTheOutroAndNeverAcceleratesManualTurns() throws {
        var score = try timingScore()
        score.slices = Array(score.slices.prefix(4))
        for (i, count) in [4, 5, 4, 3].enumerated() { score.slices[i].estimatedMeasures = count }
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 18, endingAt: 70)
        let timeline = PlaybackTimeline(timing)
        XCTAssertEqual(timeline.estimatedEnd, 32)
        XCTAssertEqual(timeline.time(for: 2), 18)
        XCTAssertEqual(timeline.visit(at: 18), 2)
    }

    func testBrowsingBackInLineModeHoldsUntilTheNextPageBoundary() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var track = BackingTrack(name: "줄 연습", source: .youtube("M7lc1UVf-VE"), method: .line)
        var timing = RowTiming(score: score)
        for visit in 1...5 { try timing.mark(visit: visit, at: Double(visit * 4)) }
        track.rowTiming = timing
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.update(time: 10, length: 24, running: true)
        XCTAssertEqual(session.page, 1)
        session.turn(to: 0, wide: false)
        session.update(time: 12, length: 24, running: true)
        XCTAssertEqual(session.page, 0)
        session.update(time: 16, length: 24, running: true)
        XCTAssertEqual(session.page, 2)
    }

    func testDirectScreenMarkUsesKnownMeasureCountsWhenRotatedButCannotInventLaterTurns() throws {
        var score = try timingScore()
        for (i, count) in [4, 5, 4, 3, 5, 4].enumerated() { score.slices[i].estimatedMeasures = count }
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 18)
        let decoded = try JSONDecoder().decode(RowTiming.self, from: JSONEncoder().encode(timing))
        let timeline = PlaybackTimeline(decoded)
        XCTAssertEqual(timeline.time(for: 1), 8)
        XCTAssertEqual(timeline.time(for: 2), 18)
        XCTAssertNil(timeline.time(for: 3))
        XCTAssertEqual(timeline.visit(at: 100), 2)
        XCTAssertEqual(decoded.times, [2: 18])
    }

    func testPlaybackStartsTheFirstLineOnTheVideoClockWithoutAnExtraTap() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: score.id) }
        var track = BackingTrack(name: "영상", source: .youtube("M7lc1UVf-VE"), method: .firstLine)
        track.mediaDuration = 60
        track.detectedStart = 4 // A local-file hint can never override the video clock.
        try session.select(track)
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: Array(repeating: 0, count: 6), responsive: true)
        session.changeRate(0.5)
        session.togglePlay()
        now = now.advanced(by: .seconds(8))
        session.tick()
        XCTAssertFalse(session.startsOnTurn)
        XCTAssertTrue(session.canFinishFirstLine)
        XCTAssertNil(session.active?.rowTiming)
        XCTAssertEqual(session.highlightedVisit, 0)
        session.finishFirstLine()
        let timing = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertEqual(timing.guide?.start, 0)
        XCTAssertEqual(timing.time(for: 1), 4)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 8)
        XCTAssertEqual(session.page, 1)
        XCTAssertTrue(session.playing)
        XCTAssertNil(session.video)
    }

    func testARecordedTurnBeforeTheSoundHintTakesPrecedence() throws {
        let chart = try timingScore()
        var track = BackingTrack(name: "전주", source: .audio("wav"))
        track.mediaDuration = 90
        track.detectedStart = 3
        var timing = RowTiming(score: chart)
        try timing.mark(visit: 1, at: 7)
        track.rowTiming = timing
        XCTAssertEqual(track.startForRecordedTurns, 3)
        try timing.enable(.recordedTurns, from: track.startForRecordedTurns, score: chart)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 11)
        timing.disableAutomatic()
        try timing.mark(visit: 1, at: 2)
        track.rowTiming = timing
        XCTAssertEqual(track.startForRecordedTurns, 0)
        try timing.enable(.recordedTurns, from: track.startForRecordedTurns, score: chart)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 4)
    }

    func testRecordButtonOverridesLinkedAutoGuideAndContinuesFromDisplayedPage() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var track = BackingTrack(name: "반복 연습", source: .youtube("M7lc1UVf-VE"))
        track.linked = true
        var timing = RowTiming(score: score)
        try timing.enable(.firstLine(end: 5), from: 0, score: score)
        try timing.mark(visit: 5, at: 30)
        track.rowTiming = timing
        try session.save(track)
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 8.21, length: 36, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.page, 1)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.seconds, 8.21)
        XCTAssertEqual(session.recordedTime, 8.2)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [2: 8.2, 5: 30])
        session.update(time: 24.24, length: 36, running: true)
        XCTAssertEqual(session.page, 1, "자동 예상 시각이 지나도 다음 입력까지 현재 화면을 유지한다")
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.page, 2)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.recordedTime, 24.2)
        let saved = try XCTUnwrap(session.store.loadTiming()).standalone(for: score)
        XCTAssertEqual(saved.rowTiming?.times, [2: 8.2, 4: 24.2, 5: 30])
        XCTAssertEqual(saved.rowTiming?.guide, timing.guide)
        XCTAssertNil(saved.rowTiming?.endTime, "The reference length is not a score mark.")
        let live = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertEqual(live.endTime, 36)
        XCTAssertEqual(live.withoutReferenceEnd, saved.rowTiming)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.active?.rowTiming, live)
        XCTAssertEqual(session.active?.id, track.id)
        XCTAssertEqual(try session.store.load().first, track, "The historical take must not be overwritten")
        XCTAssertEqual(session.page, 2)
        XCTAssertNil(session.message)
        session.rewind()
        XCTAssertNil(session.recordedTime)
        session.configure(entries: Array(0..<6), retained: [0, 0, 0, 0, 0, 0], responsive: true)
        session.seek(8.1)
        XCTAssertEqual(session.page, 1)
        session.seek(8.2)
        XCTAssertEqual(session.page, 2)
        session.seek(24.2)
        XCTAssertEqual(session.page, 4)
    }

    func testRecordButtonSkipsZeroAndEndAndCanStampWhilePausedWithoutSeeking() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var track = BackingTrack(name: "정지", source: .youtube("M7lc1UVf-VE"))
        track.mediaDuration = 50
        try session.select(track)
        session.configure(entries: [0, 1, 3, 5], retained: [0, 0, 1, 1], responsive: true)
        for second in [0, 0.04, 49.99, 50] {
            session.seek(second)
            session.recordNextTurn(pageCount: 4, wide: false)
            XCTAssertFalse(session.recording)
            XCTAssertEqual(session.page, 0)
            XCTAssertTrue(try session.store.load().isEmpty)
        }
        session.seek(4.26)
        session.turn(to: 1, wide: true)
        XCTAssertNil(session.active?.rowTiming)
        session.recordNextTurn(pageCount: 4, wide: true)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.active?.rowTiming?.times, [3: 4.3])
        XCTAssertEqual(session.seconds, 4.26)
        XCTAssertFalse(session.playing)
        session.recordNextTurn(pageCount: 4, wide: true)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [3: 4.3])
        XCTAssertNil(session.message)
        session.finishRecording()
        XCTAssertFalse(session.recording)
        XCTAssertEqual(session.page, 2)
        session.update(time: 4.26, length: 50, running: false)
        XCTAssertEqual(session.page, 2)
    }

    func testRecordButtonReplacesOnlyNextLegacyCueAndStopsAtLastPage() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var track = BackingTrack(name: "이전 배치", source: .youtube("M7lc1UVf-VE"))
        track.cues = [10, 20]
        track.order = score.slices.map(\.id)
        track.wide = false
        track.linked = true
        try session.select(track)
        session.update(time: 7.6, length: 60, running: true)
        session.recordNextTurn(pageCount: 3, wide: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.recordedTime, 7.6)
        XCTAssertEqual(session.seconds, 7.6)
        XCTAssertTrue(session.playing)
        session.update(time: 15, length: 60, running: true)
        session.recordNextTurn(pageCount: 3, wide: true)
        session.update(time: 25, length: 60, running: true)
        session.recordNextTurn(pageCount: 3, wide: true)
        XCTAssertEqual(session.page, 2)
        let saved = try XCTUnwrap(session.store.loadTiming()).standalone(for: score)
        XCTAssertEqual(saved.cues, [7.6, 15])
        XCTAssertEqual(saved.wide, false)
        XCTAssertNil(saved.rowTiming)
        XCTAssertNil(session.message)
    }

    func testRecordFailureLeavesPageAndExistingFileUntouched() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        let track = BackingTrack(name: "보호", source: .youtube("M7lc1UVf-VE"))
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.update(time: 10, length: 60, running: true)
        let file = session.store.timingURL
        let original = Data("unreadable".utf8)
        try original.write(to: file)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.active, track)
        XCTAssertFalse(session.recording)
        XCTAssertNil(session.recordedTime)
        XCTAssertNotNil(session.message)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testPrintedGuideUsesTheScoreClockAfterTheLeadInAndSurvivesReopening() throws {
        for song in Song.allCases {
            var score = try timingScore()
            score.arrangement = song
            let session = BackingSession(score: score)
            defer { session.disconnect() }
            let track = BackingTrack(name: "원곡", source: .youtube("M7lc1UVf-VE"))
            try session.select(track)
            let map = BeatMap(song: song)
            session.configure(entries: Array(map.starts.indices), retained: map.starts.map { _ in 0 }, responsive: true)
            session.update(time: 3.4, length: 500, running: true)
            try loadGuide(session, basis: .printed)
            XCTAssertTrue(session.playing)
            XCTAssertFalse(session.recording)
            let saved = try XCTUnwrap(BackingStore(score: score).load().first?.rowTiming)
            XCTAssertTrue(saved.times.isEmpty)
            XCTAssertNil(saved.endTime)
            let clock = PlaybackTimeline(saved)
            for (index, beat) in map.starts.enumerated().dropFirst() {
                let expected = 3.4 + Double(beat) * 60 / (song == .horizon ? 73 : 109)
                XCTAssertEqual(try XCTUnwrap(clock.time(for: index)), expected, accuracy: 0.0001)
                session.update(time: expected - 0.01, length: 500, running: true)
                XCTAssertEqual(session.page, index - 1)
                session.update(time: expected + 0.01, length: 500, running: true)
                XCTAssertEqual(session.page, index)
            }
            XCTAssertTrue(session.missingEntries.isEmpty)
            session.rewind()
            XCTAssertEqual(session.page, 0)
            session.seek(3.4)
            XCTAssertEqual(session.page, 0)
            try switchToScreen(session)
            XCTAssertNil(session.active?.rowTiming?.guide)
            XCTAssertTrue(session.startsOnTurn)
            session.seek(90)
            XCTAssertEqual(session.page, 0)
        }
    }

    func testFirstLineIsIndependentOfDisplayedRowsAndIncludesOnlyTheMusic() throws {
        var score = try timingScore()
        for (i, count) in [4, 5, 4, 4, 3, 4].enumerated() { score.slices[i].estimatedMeasures = count }
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "연습", source: .youtube("M7lc1UVf-VE"), method: .firstLine))
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 5, length: 70, running: true)
        session.startLineHere()
        XCTAssertTrue(session.measuringFirstLine)
        XCTAssertNil(session.active?.rowTiming)
        session.update(time: 13, length: 70, running: true)
        session.finishFirstLine()
        XCTAssertFalse(session.measuringFirstLine)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.page, 0, "둘째 줄도 현재 화면에 있다")
        let timing = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertEqual(try session.store.loadTiming()?.rows, timing)
        let clock = PlaybackTimeline(timing)
        XCTAssertEqual((0...5).compactMap { clock.time(for: $0) }, [0, 13, 23, 31, 39, 45])
        XCTAssertTrue(timing.times.isEmpty)
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: Array(repeating: 0, count: 6), responsive: true)
        XCTAssertEqual(session.page, 1)
        session.update(time: 22.9, length: 70, running: true)
        XCTAssertEqual(session.page, 1)
        session.update(time: 23, length: 70, running: true)
        XCTAssertEqual(session.page, 2)
        session.turn(to: 3, wide: true)
        XCTAssertFalse(session.recording)
        XCTAssertEqual(session.active?.rowTiming, timing)
        session.seek(23)
        XCTAssertEqual(session.page, 2)
    }

    func testUncertainMeasuresUseEqualRowsAndDirectCorrectionsOutliveTheEstimate() throws {
        var score = try timingScore()
        score.slices[0].estimatedMeasures = 4
        score.slices[1].estimatedMeasures = 8
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "미확인", source: .youtube("M7lc1UVf-VE"), method: .firstLine))
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: Array(repeating: 0, count: 6), responsive: true)
        session.update(time: 0, length: 70, running: true)
        session.startLineHere()
        session.update(time: 9, length: 70, running: true)
        session.finishFirstLine()
        var track = try XCTUnwrap(session.active)
        let before = try XCTUnwrap(track.rowTiming)
        XCTAssertEqual(PlaybackTimeline(before).time(for: 2), 18)
        XCTAssertEqual(PlaybackTimeline(before).time(for: 5), 45)
        try track.rowTiming?.mark(visit: 3, at: 25)
        try session.save(track)
        XCTAssertEqual(PlaybackTimeline(track.rowTiming).time(for: 2), 17)
        XCTAssertEqual(PlaybackTimeline(track.rowTiming).time(for: 3), 25)
        try switchToScreen(session)
        XCTAssertNil(session.active?.rowTiming?.guide)
        XCTAssertEqual(session.active?.rowTiming?.times, [1: 9, 3: 25])
        XCTAssertEqual(session.missingEntries, [4, 5])
        session.startLineHere()
        XCTAssertNil(session.active?.rowTiming?.guide)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [1: 9, 3: 25])
    }

    func testDirectForecastNeverExtendsPlaybackBeyondRecordedScreen() throws {
        var score = try timingScore()
        score.arrangement = .horizon
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "이미 기록한 곡", source: .youtube("M7lc1UVf-VE"), method: .screen))
        session.configure(entries: [0, 2, 4, 6], retained: [0, 1, 1, 1], responsive: true)
        session.update(time: 18, length: 180, running: true)
        session.recordNextTurn(pageCount: 4, wide: false)
        session.finishRecording()
        XCTAssertEqual(session.missingEntries, [4, 6])
        XCTAssertEqual(session.screenTiming?.duration, 16)
        XCTAssertEqual(session.screenTiming?.estimated, true)
        session.update(time: 60, length: 180, running: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 18])
        XCTAssertNil(session.active?.rowTiming?.guide)
    }

    func testTwoManualTurnsIgnoreTheLeadInWhenProjectingFutureBars() throws {
        var score = try timingScore()
        for (i, count) in [4, 5, 4, 3, 5, 4].enumerated() { score.slices[i].estimatedMeasures = count }
        var timing = RowTiming(score: score)
        // Six seconds of speech, then two seconds per measure.
        try timing.mark(visit: 1, at: 14)
        try timing.mark(visit: 2, at: 24)
        XCTAssertNil(PlaybackTimeline(timing).time(for: 3))
        try timing.enable(.recordedTurns, from: 0, score: score)
        let clock = PlaybackTimeline(timing)
        XCTAssertEqual(timing.times, [1: 14, 2: 24])
        XCTAssertEqual((0..<6).compactMap { clock.time(for: $0) }, [0, 14, 24, 32, 38, 48])
        timing.removeLast()
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 31.5)
        timing.removeLast()
        XCTAssertNil(timing.guide)
    }

    func testRecognizedTempoRequiresAllRowsAndStaysFixedWhenRescanned() throws {
        var score = try timingScore()
        score.printedTempo = PrintedTempo(bpm: 120, beatsPerMeasure: 3)
        for i in 0..<5 { score.slices[i].estimatedMeasures = i + 1 }
        var timing = RowTiming(score: score)
        XCTAssertThrowsError(try timing.enable(.printed, from: 0, score: score))
        XCTAssertFalse(BackingSession(score: score).hasPrintedTempo)
        score.slices[5].estimatedMeasures = 2
        try timing.enable(.printed, from: 1, score: score)
        score.printedTempo = PrintedTempo(bpm: 95, beatsPerMeasure: 4)
        score.slices[1].estimatedMeasures = 9
        XCTAssertTrue(timing.matches(score))
        let stored = try JSONEncoder().encode(timing)
        let back = try JSONDecoder().decode(RowTiming.self, from: stored)
        let clock = PlaybackTimeline(back)
        XCTAssertEqual((0..<6).compactMap { clock.time(for: $0) }, [0, 2.5, 5.5, 10, 16, 23.5])
        for tempo in [PrintedTempo(bpm: 0, beatsPerMeasure: 4), PrintedTempo(bpm: 120, beatsPerMeasure: 8)] {
            score.printedTempo = tempo
            XCTAssertFalse(BackingSession(score: score).hasPrintedTempo)
            XCTAssertThrowsError(try timing.enable(.printed, from: 0, score: score))
        }
    }

    func testFirstLineUsesMediaTimeThroughPauseSpeedChangesAndAbortedAttempts() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        defer { session.disconnect() }
        var track = BackingTrack(name: "첫 줄", source: .youtube("M7lc1UVf-VE"), method: .firstLine)
        track.mediaDuration = 100
        try session.select(track)
        session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
        session.startLineHere()
        session.finishFirstLine()
        XCTAssertTrue(session.measuringFirstLine)
        XCTAssertFalse(session.canFinishFirstLine)
        XCTAssertTrue(try session.store.load().isEmpty)
        session.seek(4)
        XCTAssertFalse(session.measuringFirstLine)
        session.startLineHere()
        session.changeRate(0.5)
        now = now.advanced(by: .seconds(4))
        session.pause()
        XCTAssertEqual(session.seconds, 6, accuracy: 0.001)
        now = now.advanced(by: .seconds(20))
        session.changeRate(2)
        session.togglePlay()
        now = now.advanced(by: .seconds(2))
        session.finishFirstLine()
        let saved = try XCTUnwrap(try session.store.loadTiming()?.rows)
        XCTAssertEqual(saved.guide?.start, 4)
        XCTAssertEqual(saved.time(for: 1), 10)
        XCTAssertEqual(PlaybackTimeline(saved).time(for: 3), 22)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.remeasureFirstLine()
        XCTAssertEqual(session.seconds, 4)
        XCTAssertEqual(session.highlightedVisit, 0)
        session.rewind()
        XCTAssertFalse(session.measuringFirstLine)
        XCTAssertNil(session.highlightedVisit)
        XCTAssertEqual(session.active?.rowTiming, saved)
        session.remeasureFirstLine()
        session.disconnect()
        XCTAssertFalse(session.measuringFirstLine)
        XCTAssertFalse(session.needsFirstLine)
        XCTAssertEqual(try session.store.loadTiming()?.rows, saved)
    }

    func testNewTakeReplacesOnlyAutomaticGuideAndUsesUnequalBeatsAcrossEveryVisit() throws {
        var score = try timingScore()
        score.arrangement = .horizon
        let map = BeatMap(song: .horizon)
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "다른 속도", source: .youtube("M7lc1UVf-VE"), method: .firstLine))
        session.configure(entries: [0, 3, 5], retained: [0, 1, 1], responsive: true)
        session.update(time: 2, length: 500, running: true)
        try loadGuide(session, basis: .firstLine(end: 16))
        session.update(time: 78, length: 500, running: true)
        session.remeasureFirstLine()
        XCTAssertEqual(session.page, 0)
        // Rehearsing seeks the silent player to its original 2s start and resets its anchor.
        now = now.advanced(by: .seconds(8))
        session.tick()
        XCTAssertEqual(session.seconds, 10)
        session.finishFirstLine()
        let timing = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertTrue(timing.times.isEmpty)
        let clock = PlaybackTimeline(timing)
        XCTAssertEqual(clock.time(for: 2), 20)
        for (i, beat) in map.starts.enumerated().dropFirst() {
            let time = 2 + Double(beat) * 0.5
            XCTAssertEqual(clock.time(for: i), time)
            session.seek(time)
            XCTAssertEqual(session.highlightedVisit, i)
        }
        var corrected = try XCTUnwrap(session.active)
        try corrected.rowTiming?.mark(visit: 3, at: 27)
        try session.save(corrected)
        XCTAssertFalse(session.canRemeasure)
        session.remeasureFirstLine()
        XCTAssertFalse(session.measuringFirstLine)
        XCTAssertEqual(session.active, corrected)
    }

    func testGuideValidationAndMetadataChangesDoNotInvalidateOriginalPerformance() throws {
        var score = try timingScore()
        for i in score.slices.indices { score.slices[i].estimatedMeasures = 4 }
        var timing = RowTiming(score: score)
        XCTAssertThrowsError(try timing.enable(.printed, from: 0, score: score))
        XCTAssertThrowsError(try timing.enable(.recordedTurns, from: 0, score: score))
        for start in [-1, .nan, .infinity, 10, 11] {
            XCTAssertThrowsError(try timing.enable(.firstLine(end: 10), from: start, score: score))
        }
        try timing.enable(.firstLine(end: 10), from: 2, score: score)
        XCTAssertThrowsError(try timing.mark(visit: 1, at: 1))
        XCTAssertThrowsError(try timing.mark(visit: 1, at: 2.1))
        XCTAssertThrowsError(try timing.mark(visit: 2, at: 9))
        try timing.mark(visit: 3, at: 28)
        let encoded = try JSONEncoder().encode(timing)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let guide = try XCTUnwrap(fields["guide"] as? [String: Any])
        for measures in [[4], [4, 4, 4, 0, 4, 4], [4, 4, 4, 100, 4, 4]] {
            var bad = guide
            bad["measures"] = measures
            fields["guide"] = bad
            XCTAssertThrowsError(try JSONDecoder().decode(RowTiming.self, from: JSONSerialization.data(withJSONObject: fields)))
        }
        score.slices[1].estimatedMeasures = 7
        XCTAssertTrue(timing.matches(score))
        let reloaded = try JSONDecoder().decode(RowTiming.self, from: encoded)
        XCTAssertEqual(reloaded, timing)
        XCTAssertEqual(reloaded.guide?.measures, Array(repeating: 4, count: 6))
        score.slices[1].top = 0.15
        XCTAssertNil(score.slices[1].estimatedMeasures)
        XCTAssertFalse(timing.matches(score))
        timing.reset()
        XCTAssertNil(timing.guide)
        XCTAssertNil(PlaybackTimeline(timing).time(for: 1))
    }

    func testAutomaticStopsAtMediaEndAndDoesNotOfferAnUnreachableTurn() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "짧은 반주", source: .youtube("M7lc1UVf-VE"), method: .firstLine))
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: Array(repeating: 0, count: 6), responsive: true)
        session.update(time: 0, length: 10, running: true)
        session.startLineHere()
        session.update(time: 5, length: 10, running: true)
        session.finishFirstLine()
        XCTAssertEqual(session.editingTimes(for: try XCTUnwrap(session.active?.rowTiming)), [1: 5])
        XCTAssertEqual(session.missingEntries, [2, 3, 4, 5])
        session.update(time: 10, length: 10, running: false)
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        XCTAssertEqual(session.page, 0)
    }

    func testTimestampCorrectionsCannotCrossNeighborsAndRepeatVisitsKeepTheirOwnTime() throws {
        var track = BackingTrack(name: "연습", source: .audio("wav"))
        for (index, time) in [32.0, 71, 97, 124, 150, 177].enumerated() {
            try track.mark(page: index + 1, at: time)
        }
        XCTAssertThrowsError(try track.mark(page: 1, at: 71))
        XCTAssertThrowsError(try track.mark(page: 3, at: 50))
        XCTAssertThrowsError(try track.mark(page: 8, at: 300))
        try track.mark(page: 5, at: 150.12)
        track.lead = 1
        XCTAssertEqual(track.time(for: 5), 150.1)
        XCTAssertEqual(track.page(at: 149.0), 4)
        XCTAssertEqual(track.page(at: 149.1), 5)
        XCTAssertEqual(track.page(at: 71), 2)
        XCTAssertEqual(track.page(at: 0), 0)
    }

    func testYouTubeAcceptsShareAndWatchLinksButNeverArbitraryWebContent() {
        for link in ["https://youtu.be/M7lc1UVf-VE?t=3", "https://music.youtube.com/watch?v=M7lc1UVf-VE&list=abc",
                     "www.youtube.com/shorts/M7lc1UVf-VE"] {
            XCTAssertEqual(BackingTrack.youtubeID(link), "M7lc1UVf-VE")
        }
        for link in ["https://notyoutube.com/watch?v=M7lc1UVf-VE", "https://youtu.be/bad", "https://youtu.be/ab%27cdefghij"] {
            XCTAssertNil(BackingTrack.youtubeID(link))
        }
    }

    func testSearchEncodesOnlyExplicitQueryAndRecognizesOfficialVideoPages() throws {
        let text = "  가호 + 기타 & 베이스 #1?  "
        let url = try XCTUnwrap(YouTubeSearch.url(for: text))
        XCTAssertEqual(url.host, "m.youtube.com")
        XCTAssertEqual(url.path, "/results")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "search_query", value: "가호 + 기타 & 베이스 #1?")])
        XCTAssertFalse(url.absoluteString.contains("+"))
        XCTAssertNil(YouTubeSearch.url(for: " \n "))
        XCTAssertNil(YouTubeSearch.videoID(at: url))
        XCTAssertEqual(YouTubeSearch.videoID(at: URL(string: "https://m.youtube.com/watch?v=M7lc1UVf-VE&list=abc")), "M7lc1UVf-VE")
        for origin in ["http://youtube.com", "https://youtube.com:8080", "https://youtube.com.host.example",
                       "https://user@youtube.com", "https://consent.google.com", "file:///tmp"] {
            XCTAssertNil(YouTubeSearch.videoID(at: URL(string: "\(origin)/watch?v=M7lc1UVf-VE")))
        }
    }

    /// Stands in for YouTube. It keeps every request and sends nothing.
    @MainActor private final class SilentYouTube {
        private(set) var pages = [NSObject]()
        private(set) var addresses = [URL?]()

        func load(_ web: WKWebView, _ request: URLRequest) -> AnyObject? {
            pages.append(NSObject())
            addresses.append(request.url)
            return pages.last
        }
    }

    func testSearchWithoutAnAnswerEndsWithAReasonAndCanBeRepeated() async throws {
        allowTestPlayer()
        let youTube = SilentYouTube()
        let browser = SearchBrowser(query: "연습 반주", limit: .zero, load: youTube.load)
        XCTAssertNil(browser.searched)
        try browser.search()
        XCTAssertTrue(browser.loading)
        await browser.deadline?.value
        XCTAssertFalse(browser.loading)
        XCTAssertNotNil(browser.failure)
        // The first page may still report. The reason stays until the musician searches again.
        browser.started(youTube.pages[0])
        browser.appeared(youTube.pages[0])
        browser.finished(youTube.pages[0])
        XCTAssertFalse(browser.loading)
        XCTAssertNotNil(browser.failure)
        try browser.search()
        XCTAssertTrue(browser.loading)
        XCTAssertNil(browser.failure)
        XCTAssertEqual(youTube.addresses, Array(repeating: YouTubeSearch.url(for: "연습 반주"), count: 2))
        browser.stop()
    }

    func testSearchingAgainSendsTheCorrectedWords() async throws {
        allowTestPlayer()
        let youTube = SilentYouTube()
        let browser = SearchBrowser(query: "연슫 반주", limit: .zero, load: youTube.load)
        try browser.search()
        await browser.deadline?.value
        XCTAssertNotNil(browser.failure)
        browser.query = " 연습 반주 "
        XCTAssertEqual(browser.searched, "연슫 반주")
        try browser.search()
        XCTAssertEqual(youTube.addresses.last, YouTubeSearch.url(for: "연습 반주"))
        XCTAssertEqual(browser.searched, "연습 반주")
        browser.stop()
    }

    func testSearchingAgainAfterWithdrawingConsentSendsNothing() async throws {
        allowTestPlayer()
        let youTube = SilentYouTube()
        let browser = SearchBrowser(query: "연습 반주", limit: .zero, load: youTube.load)
        try browser.search()
        await browser.deadline?.value
        UserDefaults.standard.set(false, forKey: YouTubeConsent.key)
        XCTAssertThrowsError(try browser.search()) {
            XCTAssertEqual($0.localizedDescription, BackingError.consentRequired.localizedDescription)
        }
        XCTAssertEqual(youTube.addresses.count, 1)
        XCTAssertFalse(browser.loading)
        XCTAssertNotNil(browser.failure)
    }

    func testNewSearchIgnoresWhatTheEarlierOneStillReports() throws {
        allowTestPlayer()
        let youTube = SilentYouTube()
        let browser = SearchBrowser(query: "하나", limit: .seconds(3600), load: youTube.load)
        try browser.search()
        let first = try XCTUnwrap(browser.deadline)
        try browser.search()
        XCTAssertTrue(first.isCancelled)
        browser.finished(youTube.pages[0])
        browser.failed(youTube.pages[0], URLError(.timedOut))
        XCTAssertTrue(browser.loading)
        XCTAssertNil(browser.failure)
        browser.finished(youTube.pages[1])
        XCTAssertFalse(browser.loading)
        XCTAssertNil(browser.failure)
        XCTAssertEqual(browser.deadline?.isCancelled, true)
        try browser.search()
        browser.failed(youTube.pages[2], URLError(.notConnectedToInternet))
        XCTAssertFalse(browser.loading)
        XCTAssertNotNil(browser.failure)
        try browser.search()
        browser.stop()
        XCTAssertEqual(browser.deadline?.isCancelled, true)
    }

    func testResultsAlreadyOnScreenOutlastTheLimit() async throws {
        allowTestPlayer()
        let youTube = SilentYouTube()
        let browser = SearchBrowser(query: "느린 그림", limit: .zero, load: youTube.load)
        try browser.search()
        browser.appeared(youTube.pages[0])
        await browser.deadline?.value
        XCTAssertFalse(browser.loading)
        XCTAssertNil(browser.failure)
    }

    func testTracksWithTheSameNameAreToldApartWhenHeard() {
        func audio(_ name: String, _ length: Double) -> BackingTrack {
            var track = BackingTrack(name: name, source: .audio("wav"))
            track.mediaDuration = length
            return track
        }
        let video = BackingTrack(name: "연습", source: .youtube("M7lc1UVf-VE"))
        let tracks = [audio("연습", 34), audio("연습", 34), audio("연습", 61), video, audio("혼자", 34)]
        XCTAssertEqual(Set(tracks.map { $0.spokenName(among: tracks) }).count, tracks.count)
        XCTAssertEqual(tracks[4].spokenName(among: tracks), "혼자")
        XCTAssertTrue(tracks[2].spokenName(among: tracks).contains("1:01"))
        XCTAssertEqual(tracks.map { $0.place(among: tracks) != nil }, [true, true, false, false, false])
    }

    private func allowTestPlayer() {
        let key = YouTubeConsent.key
        let previous = UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        addTeardownBlock { UserDefaults.standard.set(previous, forKey: key) }
    }

    func testSelectingSameVideoFromSearchReopensPlayerWithoutDuplicatingOrErasingMarks() throws {
        allowTestPlayer()
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        let link = "https://m.youtube.com/watch?v=M7lc1UVf-VE"
        try session.connectSearchResult(link, name: "원곡")
        let original = try XCTUnwrap(session.active?.id)
        XCTAssertNotNil(session.video)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.video?.receive(["revision": 0, "time": 0.0, "length": 120.0, "state": -1])
        session.update(time: 8.0, length: 120, running: true)
        session.turn(to: 1, wide: false)
        XCTAssertNil(try session.store.loadTiming(), "일반 넘김은 기록하지 않습니다.")
        session.turn(to: 0, wide: false)
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [2: 8])
        session.disconnect()
        try session.connectSearchResult(link, name: "두 번째 검색")
        XCTAssertNotNil(session.video)
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.tracks.count, 1)
        XCTAssertEqual(session.active?.id, original)
        XCTAssertEqual(session.active?.name, "원곡")
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 8])
        XCTAssertThrowsError(try session.connectSearchResult("https://example.org/watch?v=M7lc1UVf-VE", name: "다른 주소"))
        XCTAssertEqual(session.tracks.count, 1)
        session.finishVideoSetup()
        try session.selectForPlayback(XCTUnwrap(session.tracks.first))
        XCTAssertNotNil(session.video)
    }

    func testPlayerFailureCannotAdvertiseReadyOrAdvanceOnLateSamples() throws {
        allowTestPlayer()
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "외부 재생 차단")
        let player = try XCTUnwrap(session.video)
        player.receive(["error": 101, "revision": 0])
        XCTAssertFalse(session.videoReady)
        XCTAssertNotNil(session.message)
        player.receive(["time": 30.0, "length": 180.0, "state": 1, "revision": 0, "rates": [1.0], "rate": 1.0])
        XCTAssertFalse(session.videoReady)
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.seconds, 0)
        XCTAssertTrue(session.videoFailed)
        session.message = nil
        session.togglePlay()
        XCTAssertNotNil(session.video)
        XCTAssertFalse(session.video === player)
        XCTAssertFalse(session.videoFailed)
        XCTAssertFalse(session.playing)
        XCTAssertEqual(session.tracks.count, 1)
        player.receive(["error": -1, "revision": 0])
        XCTAssertNil(session.message)
    }

    func testTimingRecordsBelongToOneScoreAndOneBackingAndCannotDriftToEditedOrder() async throws {
        let source = try await arrangedScore(.horizon)
        var copy = try await ScoreLibrary.shared.importPDF(from: source.url, copyOf: source)
        let initial = copy
        addTeardownBlock { try await ScoreLibrary.shared.remove(initial) }
        let store = BackingStore(score: copy)
        var first = BackingTrack(name: "반주 A", source: .audio("wav"))
        first.order = copy.slices.map(\.id)
        try first.mark(page: 1, at: 12.4)
        let second = BackingTrack(name: "반주 B", source: .youtube("M7lc1UVf-VE"))
        try store.save([first, second])
        XCTAssertTrue(try BackingStore(score: source).load().isEmpty)
        let restored = BackingSession(score: copy)
        XCTAssertEqual(restored.tracks.map(\.cues), [[12.4], []])
        copy.slices.swapAt(0, 1)
        XCTAssertFalse(first.matches(copy))
        try restored.remove(second)
        XCTAssertEqual(try store.load(), [first])
    }

    /// iPad can show one score in two windows. Each keeps the list it read when it opened.
    func testTwoWindowsKeepEachOthersBackingTracks() async throws {
        let score = try await arrangedScore(.horizon)
        let store = BackingStore(score: score)
        let shared = BackingTrack(name: "MR", source: .youtube("M7lc1UVf-VE"))
        try store.save([shared])
        let left = BackingSession(score: score), right = BackingSession(score: score)
        let added = BackingTrack(name: "Left", source: .youtube("dQw4w9WgXcQ"))
        try left.save(added)
        try right.rename(shared, to: "Right")
        XCTAssertEqual(try store.load().map(\.name), ["Right", "Left"])
        XCTAssertEqual(right.tracks.map(\.name), ["Right", "Left"])
        try right.save(BackingTrack(name: "Third", source: .youtube("aqz-KE-bpKQ")))
        try left.remove(shared)
        XCTAssertEqual(try store.load().map(\.name), ["Left", "Third"])
    }

    func testCroppedCopyRetainsLastSystemAtSameWidthWithoutChangingSavedSlices() async throws {
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let copy = try await ScoreLibrary.shared.importPDF(from: score.url, copyOf: score)
        addTeardownBlock { try await ScoreLibrary.shared.remove(copy) }
        let book = Repertoire()
        book.open(copy)
        let pages = book.layout(for: CGSize(width: 420, height: 820)).pages
        let carry = try XCTUnwrap(pages[1].regions.first)
        XCTAssertEqual(carry.page, 1)
        XCTAssertEqual(carry.top * carry.aspect, 1.071, accuracy: 0.001)
        XCTAssertEqual(pages[1].regions.last?.page, 2)
        XCTAssertEqual(Set(pages.map(\.paperHeight)).count, 1)
        book.keepLastLine = false
        XCTAssertEqual(book.importedPages[1].regions.map(\.page), [2])
        XCTAssertEqual(book.selection, copy)
    }

    func testPlaybackClockDrivesLoopAndOnlyLinkedTurnsSeek() async throws {
        let score = try await arrangedScore(.horizon)
        let book = Repertoire()
        book.open(score)
        let session = try XCTUnwrap(book.backing)
        var track = BackingTrack(name: "구간 반복", source: .youtube("M7lc1UVf-VE"))
        track.cues = [4, 8, 12, 16, 20, 24]
        track.wide = true
        try session.select(track)
        defer { session.disconnect() }
        let size = CGSize(width: 390, height: 700)
        session.update(time: 20.1, length: 30, running: false)
        XCTAssertEqual(book.layout(for: size).current.id, 11)
        book.turn(1, size: size)
        XCTAssertEqual(session.seconds, 20.1)
        session.update(time: 20.2, length: 30, running: true)
        XCTAssertEqual(book.layout(for: size).current.id, 13)
        track.linked = true
        try session.save(track)
        book.turn(1, size: size)
        XCTAssertEqual(session.seconds, 24)
        session.pause()

        let instant = ContinuousClock.now
        let clock = BackingSession(score: score, now: { instant })
        try clock.select(track)
        defer { clock.disconnect() }
        clock.seek(1)
        clock.markLoop()
        clock.seek(7)
        clock.markLoop()
        clock.update(time: 6.9, length: 30, running: true)
        XCTAssertEqual(clock.page, 1)
        clock.update(time: 7.1, length: 30, running: true)
        XCTAssertEqual(clock.seconds, 1.1, accuracy: 0.001)
        XCTAssertEqual(clock.page, 0)
        clock.clearLoop()
        clock.update(time: 7.1, length: 30, running: true)
        XCTAssertEqual(clock.page, 1)
    }

    func testSparseVisitsKeepRepeatOccurrencesAndRejectCrossedOrInvalidTimes() throws {
        let first = ScoreSlice(page: 1, top: 0, bottom: 0.5)
        let score = SavedScore(title: "반복", slices: [first, ScoreSlice(page: 2), first.duplicate()])
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 19.94)
        try timing.mark(visit: 1, at: 8.26)
        XCTAssertEqual(timing.time(for: 0), 0)
        XCTAssertEqual(timing.times, [1: 8.3, 2: 19.9])
        XCTAssertEqual(timing.visit(at: 19.8), 1)
        XCTAssertEqual(timing.visit(at: 19.9), 2)
        for (visit, time) in [(0, 1.0), (3, 30), (1, 20), (2, 8), (1, .nan), (1, .infinity)] {
            XCTAssertThrowsError(try timing.mark(visit: visit, at: time))
        }
        XCTAssertEqual(timing.times, [1: 8.3, 2: 19.9])
    }

    func testRowIdentityUsesEditedRowsAndRecognizedOccurrenceOrder() throws {
        var score = SavedScore(title: "줄 편집", slices: [ScoreSlice(page: 1)])
        score.rowSlices = [ScoreSlice(page: 1, top: 0, bottom: 0.4),
                           ScoreSlice(page: 1, top: 0.4, bottom: 1)]
        var timing = RowTiming(score: score)
        try timing.mark(visit: 1, at: 8)
        score.rowSlices?[1].top = 0.5
        XCTAssertFalse(timing.matches(score))
        score.arrangement = .horizon
        timing = RowTiming(score: score)
        try timing.mark(visit: 5, at: 30)
        try timing.mark(visit: 11, at: 90)
        XCTAssertEqual(timing.time(for: 5), 30)
        XCTAssertEqual(timing.time(for: 11), 90)
        XCTAssertNil(timing.time(for: 6))
    }

    func testLegacySelectionDoesNotNeedConfigureAndResponsiveStartPreservesOldCues() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        var track = BackingTrack(name: "기존 기록", source: .youtube("M7lc1UVf-VE"))
        track.cues = [4, 8]
        track.wide = true
        track.order = score.slices.map(\.id)
        try session.save(track)
        try session.select(track)
        defer { session.disconnect() }
        XCTAssertTrue(session.usesLegacyTiming)
        XCTAssertNil(session.video)
        session.update(time: 8.1, length: 30, running: false)
        XCTAssertEqual(session.page, 2)
        try session.startResponsiveTiming()
        XCTAssertFalse(session.usesLegacyTiming)
        let saved = try XCTUnwrap(BackingStore(score: score).loadTiming()).standalone(for: score)
        XCTAssertEqual(try session.store.load().first, track)
        XCTAssertEqual(saved.cues, [4, 8])
        XCTAssertEqual(saved.wide, true)
        XCTAssertEqual(saved.order, track.order)
        XCTAssertNotNil(saved.rowTiming)
        try session.useLegacyTiming()
        XCTAssertTrue(session.usesLegacyTiming)
        XCTAssertNotNil(session.active?.rowTiming)
    }

    func testRotationKeepsActualSparseTimesAndFollowsNewBoundariesWithoutStopping() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        try session.select(BackingTrack(name: "새 기록", source: .youtube("M7lc1UVf-VE")))
        defer { session.disconnect() }
        XCTAssertFalse(session.usesLegacyTiming)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 10, length: 60, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        session.update(time: 20, length: 60, running: true)
        session.turn(to: 2, wide: false)
        session.finishRecording()
        session.configure(entries: [0, 1, 3, 5], retained: [0, 1, 1, 1], responsive: true)
        XCTAssertEqual(session.seconds, 20)
        XCTAssertEqual(session.page, 2)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.missingEntries, [])
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 10, 4: 20])
        XCTAssertNil(session.message)
        session.seek(14.9)
        XCTAssertEqual(session.page, 1)
        session.seek(15)
        XCTAssertEqual(session.page, 2)
        session.seek(40)
        XCTAssertEqual(session.page, 3)
        session.seek(5)
        XCTAssertEqual(session.page, 1)
        session.seek(4.9)
        XCTAssertEqual(session.page, 0)
    }

    func testPlayingFirstForwardTapRecordsThenReplayAndRotationPreserveIt() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "반주", source: .youtube("M7lc1UVf-VE")))
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 9.96, length: 60, running: true)
        session.turn(to: 1, wide: false)
        XCTAssertTrue(session.recording)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 10])
        session.update(time: 19.95, length: 60, running: true)
        session.turn(to: 2, wide: false)
        session.rewind()
        XCTAssertFalse(session.recording)
        XCTAssertEqual(session.page, 0)
        session.update(time: 10.1, length: 60, running: true)
        XCTAssertEqual(session.page, 1)
        session.turn(to: 2, wide: false)
        XCTAssertFalse(session.recording)
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 10, 4: 20])
        session.configure(entries: [0, 1, 3, 5], retained: [0, 0, 0, 0], responsive: true)
        session.seek(39.9)
        XCTAssertEqual(session.page, 2)
        session.seek(40)
        XCTAssertEqual(session.page, 3)
        let restored = BackingSession(score: score)
        defer { restored.disconnect() }
        try restored.useScoreClock()
        restored.configure(entries: [0, 1, 3, 5], retained: [0, 0, 0, 0], responsive: true)
        // The last two lines shared one screen. The original video continues
        // to 60 s, but the independent clock uses the marked 5 s per line.
        XCTAssertEqual(restored.clockLength, 30)
        restored.seek(24.9)
        XCTAssertEqual(restored.page, 2)
        restored.seek(25)
        XCTAssertEqual(restored.page, 3)
        restored.seek(40)
        XCTAssertEqual(restored.page, 3)
        XCTAssertEqual(restored.active?.rowTiming?.times, [2: 10, 4: 20])
    }

    func testLeadCannotPassRetainedRowsWithoutTheirActualStartTime() throws {
        let score = try timingScore()
        var timing = RowTiming(score: score)
        for (visit, time) in [(1, 8.0), (2, 10), (4, 20)] { try timing.mark(visit: visit, at: time) }
        var track = BackingTrack(name: "겹침", source: .youtube("M7lc1UVf-VE"))
        track.rowTiming = timing
        track.lead = 5
        let session = BackingSession(score: score)
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.seek(7.9)
        XCTAssertEqual(session.page, 0)
        session.seek(8)
        XCTAssertEqual(session.page, 1)
        session.seek(19.9)
        XCTAssertEqual(session.page, 1)
        session.seek(20)
        XCTAssertEqual(session.page, 2)
    }

    func testEarlyTurnKeepsThePlayingLineThroughReflowAndSeek() throws {
        let score = try timingScore()
        var timing = RowTiming(score: score)
        for visit in 1...5 { try timing.mark(visit: visit, at: Double(visit * 4)) }
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: score.title, source: .score, lead: 2, rowTiming: timing, method: .line))
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: [0, 0, 0, 0, 0, 0], responsive: true)
        session.seek(7)

        // The new screen turns at 6 s, but its retained line plays until 8 s.
        session.configure(entries: [0, 2, 3, 4, 5], retained: [0, 1, 1, 1, 1], responsive: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.seek(6)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.seek(8)
        XCTAssertEqual(session.highlightedVisit, 2)
        session.seek(5.9)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.highlightedVisit, 1)
    }

    func testAutomaticLeadCanShowTheNextScreenOnlyWithTheCurrentLineStillVisible() throws {
        var score = try timingScore()
        score.arrangement = .horizon
        var track = BackingTrack(name: "미리 보기", source: .youtube("M7lc1UVf-VE"))
        track.lead = 5
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 0, length: 300, running: true)
        try loadGuide(session, basis: .printed)
        let next = Double(BeatMap(song: .horizon).starts[2]) * 60 / 73
        session.update(time: next - 5.01, length: 300, running: false)
        XCTAssertEqual(session.page, 0)
        session.update(time: next - 4.99, length: 300, running: false)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        XCTAssertEqual(session.page, 0)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.highlightedVisit, 1)
        XCTAssertTrue(session.active?.rowTiming?.times.isEmpty == true)
    }

    func testPartialTimelineUsesBeatsAndNeverCommitsEstimatesOrInfersAnUnplayedEnding() throws {
        var score = try timingScore()
        score.arrangement = .horizon
        var timing = RowTiming(score: score)
        // The first two lines have four and five bars. They are not two equal slices.
        let map = BeatMap(song: .horizon)
        let duration = Double(map.starts[2])
        try timing.mark(visit: 2, at: duration)
        let partial = PlaybackTimeline(timing)
        XCTAssertEqual(partial.time(for: 1), Double(map.starts[1]))
        XCTAssertNotEqual(partial.time(for: 1), duration / 2)
        XCTAssertNil(partial.time(for: 3))
        XCTAssertNil(timing.time(for: 1))
        try timing.mark(visit: 12, at: Double(map.starts[12]), endingAt: Double(map.end))
        let complete = PlaybackTimeline(timing)
        for (index, start) in map.starts.enumerated() {
            XCTAssertEqual(try XCTUnwrap(complete.time(for: index)), Double(start), accuracy: 0.00001)
        }
        XCTAssertNotEqual(complete.time(for: 5), complete.time(for: 11))
        XCTAssertNil(complete.time(for: map.starts.count))
        timing.removeLast()
        XCTAssertNil(timing.endTime)
        XCTAssertNil(PlaybackTimeline(timing).time(for: 3))
        XCTAssertEqual(timing.times, [2: duration])
    }

    func testPausedBrowsingAndLinkedSeekDoNotReplaceEstimatedOrMeasuredTimes() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var track = BackingTrack(name: "반주", source: .youtube("M7lc1UVf-VE"))
        try session.select(track)
        session.configure(entries: [0, 1, 3, 5], retained: [0, 0, 1, 1], responsive: true)
        session.turn(to: 1, wide: false)
        XCTAssertEqual(session.page, 1)
        XCTAssertFalse(session.recording)
        XCTAssertNil(session.active?.rowTiming)
        track.rowTiming = RowTiming(score: score)
        try track.rowTiming?.mark(visit: 2, at: 10)
        try track.rowTiming?.mark(visit: 4, at: 16)
        track.linked = true
        try session.save(track)
        XCTAssertEqual(session.estimatedEntries, [1, 3])
        XCTAssertEqual(session.missingEntries, [5])
        session.turn(to: 2, wide: false)
        XCTAssertEqual(session.seconds, 13)
        XCTAssertEqual(session.active?.rowTiming?.times, [2: 10, 4: 16])
        XCTAssertNil(session.message)
    }

    func testPausedManualPositionSurvivesReflowAndNextClockSampleUntilASeek() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "회전", source: .youtube("M7lc1UVf-VE")))
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.turn(to: 1, wide: false)
        session.configure(entries: [0, 3], retained: [0, 0], responsive: true)
        XCTAssertEqual(session.page, 0)
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: [0, 0, 0, 0, 0, 0], responsive: true)
        XCTAssertEqual(session.page, 2)
        session.update(time: 0, length: 30, running: false)
        XCTAssertEqual(session.page, 2)
        XCTAssertNil(session.active?.rowTiming)
        session.seek(0)
        XCTAssertEqual(session.page, 0)
    }

    func testLegacyRowTimingHasNoAssumedTailAndRejectsAnImpossibleEnd() throws {
        let score = try timingScore()
        var timing = RowTiming(score: score)
        try timing.mark(visit: 3, at: 12)
        let data = try JSONEncoder().encode(timing)
        var oldFile = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(oldFile["endTime"])
        let decoded = try JSONDecoder().decode(RowTiming.self, from: data)
        XCTAssertEqual(PlaybackTimeline(decoded).time(for: 1), 4)
        XCTAssertNil(PlaybackTimeline(decoded).time(for: 4))
        for end in [0, 8, 12, 1_000_000_000] {
            oldFile["endTime"] = end
            let invalid = try JSONSerialization.data(withJSONObject: oldFile)
            XCTAssertThrowsError(try JSONDecoder().decode(RowTiming.self, from: invalid))
        }
        try timing.mark(visit: 4, at: 18, endingAt: 30)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 5), 24)
        XCTAssertThrowsError(try timing.mark(visit: 4, at: 31))
        timing.reset()
        XCTAssertNil(timing.endTime)
        XCTAssertNil(PlaybackTimeline(timing).time(for: 1))
    }

    func testClearingCountsEveryHandMadeMarkOnceWithoutEstimates() throws {
        let score = try timingScore()
        var track = BackingTrack(name: "기록", source: .score)
        XCTAssertEqual(track.recordedMarks, 0)
        var timing = RowTiming(score: score)
        try timing.setFirstLine(start: 2, end: 10, score: score)
        track.rowTiming = timing
        XCTAssertEqual(track.recordedMarks, 1, "The other lines are only estimated")
        try track.rowTiming?.mark(visit: 4, at: 40)
        XCTAssertEqual(track.recordedMarks, 2)
        try track.rowTiming?.mark(visit: 1, at: 11)
        XCTAssertEqual(track.recordedMarks, 2, "A corrected end of the first line is the same mark")
        track.cues = [3, 6, 9]
        track.prefersLegacyTiming = true
        XCTAssertEqual(track.recordedMarks, 3, "Only the layout in use is cleared")
        track.prefersLegacyTiming = false
        track.rowTiming?.reset()
        XCTAssertEqual(track.recordedMarks, 0)
    }

    func testEditingAnEstimateRecomputesTheDraftOnlyUntilSaved() throws {
        let score = try timingScore()
        var track = BackingTrack(name: "보정", source: .youtube("M7lc1UVf-VE"))
        var timing = RowTiming(score: score)
        try timing.mark(visit: 4, at: 16)
        track.rowTiming = timing
        let session = BackingSession(score: score)
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 1, 2, 3, 5], retained: [0, 0, 0, 0, 0], responsive: true)
        XCTAssertEqual(session.editingTimes(for: timing), [1: 4, 2: 8, 3: 12, 4: 16])
        try timing.mark(visit: 2, at: 10)
        XCTAssertEqual(session.editingTimes(for: timing), [1: 5, 2: 10, 3: 13, 4: 16])
        XCTAssertEqual(session.active?.rowTiming?.times, [4: 16])
        session.seek(9)
        XCTAssertEqual(session.page, 2)
        track.rowTiming = timing
        try session.save(track)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.estimatedEntries, [1, 3])
        XCTAssertEqual(session.missingEntries, [5])
        XCTAssertEqual(try BackingStore(score: score).load().first?.rowTiming?.times, [2: 10, 4: 16])
        session.disconnect()
        XCTAssertEqual(session.estimatedEntries, [])
        XCTAssertEqual(session.missingEntries, [])
    }

    func testBackingFitsOneTallLineWhenRotatingAndKeepsManualSizeWhenDisconnected() async throws {
        let score = try await arrangedScore(.horizon)
        let book = Repertoire()
        book.open(score)
        book.display = ScoreDisplay()
        let size = CGSize(width: 976, height: 100)
        XCTAssertTrue(book.layout(for: size).current.isOversized)
        let session = try XCTUnwrap(book.backing)
        try session.select(BackingTrack(name: "가로", source: .youtube("M7lc1UVf-VE")))
        let backed = book.layout(for: size)
        XCTAssertFalse(backed.pages.contains(where: \.isOversized))
        XCTAssertTrue(backed.pages.allSatisfy { $0.canvasHeight(for: size.width) <= size.height + 0.01 })
        session.disconnect()
        XCTAssertTrue(book.layout(for: size).current.isOversized)
    }

    func testEveryHorizonVisitStaysVisibleAcrossActualPortraitLandscapeAndVideoLayouts() async throws {
        let score = try await arrangedScore(.horizon)
        let book = Repertoire()
        book.open(score)
        book.display = ScoreDisplay()
        let session = try XCTUnwrap(book.backing)
        defer { session.disconnect() }
        try session.select(BackingTrack(name: "회전 연습", source: .youtube("M7lc1UVf-VE")))
        let map = BeatMap(song: .horizon)
        let end = Double(map.end) / 2
        let sizes = [CGSize(width: 390, height: 440), CGSize(width: 520, height: 206),
                     CGSize(width: 840, height: 160), CGSize(width: 740, height: 635)]
        func reflow(_ size: CGSize) -> [MusicPage] {
            let pages = book.layout(for: size).pages
            session.configure(entries: pages.map(\.id), retained: pages.map { $0.id - $0.visibleStart }, responsive: true)
            return pages
        }
        let recorded = reflow(sizes[0])
        XCTAssertGreaterThan(recorded[1].id, 1)
        for index in recorded.indices.dropFirst() {
            let position = Double(map.starts[recorded[index].id]) / 2
            session.update(time: position, length: end, running: true)
            session.turn(to: index, wide: false)
        }
        let original = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertEqual(original.times.count, recorded.count - 1)
        XCTAssertEqual(original.endTime, end)
        session.rewind()
        for visit in map.starts.indices {
            let instant = Double(map.starts[visit]) / 2 + 0.05
            session.update(time: instant, length: end, running: true)
            for size in sizes {
                let pages = reflow(size)
                let current = pages[session.page]
                XCTAssertTrue((current.visibleStart..<current.visibleEnd).contains(visit), "\(size), visit \(visit)")
                XCTAssertTrue(session.playing)
                XCTAssertEqual(session.seconds, instant, accuracy: 0.0001)
                XCTAssertFalse(current.isOversized)
                XCTAssertNil(session.message)
            }
        }
        XCTAssertEqual(session.active?.rowTiming, original)
    }

    func testRetainedRestingRowTurnsWhenItBeginsAndMarkingKeepsRecordedTimes() throws {
        let plain = try timingScore()
        var timing = RowTiming(score: plain)
        for (visit, time) in [(1, 8.0), (2, 12)] { try timing.mark(visit: visit, at: time) }
        var score = plain
        score.slices[1].rests = true
        XCTAssertTrue(timing.matches(score))
        var track = BackingTrack(name: "쉼", source: .youtube("M7lc1UVf-VE"))
        track.rowTiming = timing
        let session = BackingSession(score: score)
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        XCTAssertNil(session.timingWarning)
        session.seek(7.9)
        XCTAssertEqual(session.page, 0)
        session.seek(8)
        XCTAssertEqual(session.page, 1)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.seek(8)
        XCTAssertEqual(session.page, 0)
        session.seek(12)
        XCTAssertEqual(session.page, 1)
    }

    func testRotationUsesRecordedInteriorOccurrenceRatherThanOldPageEntry() throws {
        let score = try timingScore()
        var timing = RowTiming(score: score)
        for (visit, time) in [(1, 4.0), (2, 8), (3, 12), (4, 16), (5, 20)] {
            try timing.mark(visit: visit, at: time)
        }
        var track = BackingTrack(name: "회전", source: .youtube("M7lc1UVf-VE"))
        track.rowTiming = timing
        let session = BackingSession(score: score)
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 3], retained: [0, 0], responsive: true)
        session.seek(9)
        XCTAssertEqual(session.page, 0)
        session.configure(entries: [0, 1, 2, 3, 4, 5], retained: [0, 0, 0, 0, 0, 0], responsive: true)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.seconds, 9)
    }

    func testMismatchedOrderCannotEraseStoredTimesOrRecordIntoWrongOccurrences() throws {
        var score = try timingScore()
        var track = BackingTrack(name: "순서 보존", source: .youtube("M7lc1UVf-VE"))
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 12)
        track.rowTiming = timing
        track.cues = [5, 10]
        track.order = score.slices.map(\.id)
        track.wide = false
        try BackingStore(score: score).save([track])
        score.slices.swapAt(0, 1)
        let session = BackingSession(score: score)
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.seek(5)
        XCTAssertFalse(session.canRecordNextTurn(pageCount: 3))
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertFalse(session.recording)
        XCTAssertThrowsError(try session.startResponsiveTiming())
        var edited = try XCTUnwrap(session.active)
        edited.lead = 0.1
        try session.save(edited)
        let saved = try XCTUnwrap(BackingStore(score: score).load().first)
        XCTAssertEqual(saved.rowTiming, timing)
        XCTAssertEqual(saved.cues, [5, 10])
        XCTAssertEqual(saved.order, track.order)
        XCTAssertEqual(saved.wide, false)
    }

    func testLocalClockSupportsPauseRateScrubLoopAndEndWithoutAnyVideo() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        var track = BackingTrack(name: "로컬 시계", source: .youtube("M7lc1UVf-VE"))
        track.mediaDuration = 30
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 4)
        try timing.mark(visit: 4, at: 8)
        track.rowTiming = timing
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.togglePlay()
        now = now.advanced(by: .seconds(5))
        session.tick()
        XCTAssertEqual(session.seconds, 5, accuracy: 0.001)
        XCTAssertEqual(session.page, 1)
        session.pause()
        now = now.advanced(by: .seconds(10))
        session.tick()
        XCTAssertEqual(session.seconds, 5, accuracy: 0.001)
        session.changeRate(2)
        session.togglePlay()
        now = now.advanced(by: .seconds(2))
        session.tick()
        XCTAssertEqual(session.seconds, 9, accuracy: 0.001)
        session.seek(1)
        session.markLoop()
        session.seek(7)
        session.markLoop()
        now = now.advanced(by: .seconds(4))
        session.tick()
        XCTAssertEqual(session.seconds, 3, accuracy: 0.001)
        session.clearLoop()
        session.seek(29)
        now = now.advanced(by: .seconds(2))
        session.tick()
        XCTAssertEqual(session.seconds, 30)
        XCTAssertFalse(session.playing)
        XCTAssertNil(session.video)
    }

    func testALoopKeepsTimeWithARecordingBesideIt() throws {
        let score = SavedScore(title: "반복", slices: [ScoreSlice(page: 1), ScoreSlice(page: 2)])
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        var track = BackingTrack(name: "구간", source: .youtube("M7lc1UVf-VE"))
        track.mediaDuration = 30
        try session.select(track)
        defer { session.disconnect() }
        for time in [2.0, 4.0] { session.seek(time); session.markLoop() }
        session.togglePlay()
        for _ in 0..<401 { now = now.advanced(by: .milliseconds(57)); session.tick() }
        XCTAssertEqual(session.seconds, 2 + (401 * 0.057).truncatingRemainder(dividingBy: 2), accuracy: 0.001)
        // Whoever moves past B while it plays starts again from A.
        session.seek(9)
        now = now.advanced(by: .milliseconds(50))
        session.tick()
        XCTAssertEqual(session.seconds, 2)
    }

    func testALoopGoesBackWhereTheMusicEndsBeforeB() throws {
        let score = SavedScore(title: "반복", slices: [ScoreSlice(page: 1), ScoreSlice(page: 2)])
        let session = BackingSession(score: score)
        try session.select(BackingTrack(name: "구간", source: .youtube("M7lc1UVf-VE")))
        defer { session.disconnect() }
        session.update(time: 0, length: 8, running: false)
        for time in [2.0, 7.95] { session.seek(time); session.markLoop() }
        session.update(time: 7.8, length: 7.87, running: true)
        session.update(time: 7.9, length: 7.87, running: true)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.seconds, 2.03, accuracy: 0.001)
        // A player stops by itself, a little before the length it told.
        session.update(time: 7.8, length: 7.87, running: true)
        session.update(time: 7.85, length: 7.87, running: false)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.seconds, 2)
        session.pause()
        session.update(time: 7.87, length: 7.87, running: false)
        XCTAssertFalse(session.playing, "Who has paused stays paused")
        // Nothing is left between A and an end that has come before it.
        session.update(time: 1.9, length: 2.1, running: true)
        session.update(time: 2.1, length: 2.1, running: true)
        XCTAssertFalse(session.playing)
    }

    func testClosingNewVideoRejectsLateEventsAndKeepsTrackForOfflineClock() throws {
        allowTestPlayer()
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "참고 영상")
        defer { session.disconnect() }
        let old = try XCTUnwrap(session.video)
        let id = try XCTUnwrap(session.active?.id)
        session.configure(entries: [0], retained: [0], responsive: true)
        session.update(time: 6, length: 60, running: false)
        session.finishVideoSetup()
        XCTAssertNil(session.video)
        XCTAssertEqual(session.active?.id, id)
        XCTAssertFalse(session.playing)
        old.receive(["time": 40.0, "length": 60.0, "state": 1, "revision": 0, "rates": [1.0], "rate": 1.0])
        XCTAssertEqual(session.seconds, 6)
        XCTAssertFalse(session.playing)
        session.togglePlay()
        now = now.advanced(by: .seconds(3))
        session.tick()
        XCTAssertEqual(session.seconds, 9, accuracy: 0.001)
        let saved = try XCTUnwrap(BackingStore(score: score).load().first)
        XCTAssertEqual(saved.mediaDuration, 60)
        session.disconnect()
        try session.select(saved)
        XCTAssertNil(session.video)
        XCTAssertEqual(session.duration, 60)
        session.startVideoSetup()
        XCTAssertNotNil(session.video)
        XCTAssertFalse(session.playing)
    }

    func testUndecodableBackingIndexIsNeverOverwrittenBySaveRemoveOrNewVideo() throws {
        allowTestPlayer()
        let score = try timingScore()
        let store = BackingStore(score: score)
        let index = store.folder.appending(path: "backings.json")
        let damaged = Data("{\"unfinished\":".utf8)
        try damaged.write(to: index)
        let session = BackingSession(score: score)
        let track = BackingTrack(name: "새 반주", source: .youtube("M7lc1UVf-VE"))
        XCTAssertNotNil(session.message)
        XCTAssertThrowsError(try session.save(track))
        XCTAssertThrowsError(try session.remove(track))
        XCTAssertThrowsError(try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "추가"))
        XCTAssertThrowsError(try store.save([track]))
        XCTAssertEqual(try Data(contentsOf: index), damaged)
        XCTAssertNil(session.active)
        XCTAssertTrue(session.loadFailed)
        try JSONEncoder().encode([track]).write(to: index, options: .atomic)
        session.retryLoadingTracks()
        XCTAssertEqual(session.tracks, [track])
        XCTAssertFalse(session.loadFailed)
        XCTAssertNil(session.message)
    }

    func testUnknownMediaLengthStopsAtLastRecordedTimeWithoutInventingAnEnding() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        var track = BackingTrack(name: "길이 미확인", source: .youtube("M7lc1UVf-VE"))
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 8)
        track.rowTiming = timing
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2], retained: [0, 0], responsive: true)
        session.togglePlay()
        now = now.advanced(by: .seconds(9))
        session.tick()
        XCTAssertEqual(session.seconds, 8)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.duration, 0)
        XCTAssertFalse(session.playing)
        now = now.advanced(by: .seconds(10))
        session.tick()
        XCTAssertEqual(session.seconds, 8)
    }

    func testUnrecordedTrackAllowsPreviewWithoutRecordingOrAlerts() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        var track = BackingTrack(name: "미리 듣기", source: .youtube("M7lc1UVf-VE"))
        track.mediaDuration = 60
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        XCTAssertNil(session.message)
        XCTAssertNil(session.timingWarning)
        XCTAssertEqual(session.missingEntries, [2, 4])
        session.togglePlay()
        now = now.advanced(by: .seconds(3))
        session.tick()
        XCTAssertTrue(session.playing)
        XCTAssertFalse(session.recording)
        XCTAssertEqual(session.seconds, 3, accuracy: 0.001)
        XCTAssertNil(session.message)
    }

    func testPartialRecordingCanReplayThroughLastCueWithoutBlockingOnUnrecordedTail() throws {
        let score = try timingScore()
        var now = ContinuousClock.now
        let session = BackingSession(score: score, now: { now })
        var track = BackingTrack(name: "부분 기록", source: .youtube("M7lc1UVf-VE"))
        track.mediaDuration = 60
        try session.select(track)
        defer { session.disconnect() }
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 10, length: 60, running: false)
        session.recordNextTurn(pageCount: 3, wide: false)
        session.finishRecording()
        XCTAssertNil(session.message)
        session.rewind()
        session.togglePlay()
        now = now.advanced(by: .seconds(12))
        session.tick()
        XCTAssertEqual(session.seconds, 12, accuracy: 0.001)
        XCTAssertEqual(session.page, 1)
        XCTAssertTrue(session.playing)
        XCTAssertEqual(session.missingEntries, [4])
        XCTAssertTrue(session.estimatedEntries.isEmpty)
        XCTAssertNil(session.message)
    }

    private func timingScore() throws -> SavedScore {
        let score = SavedScore(title: "타이밍 테스트", slices: (1...6).map { ScoreSlice(page: $0) })
        let folder = score.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return score
    }

    func testLastTrackIsAShortcutNotAutoplayAndRenamePreservesNewCues() throws {
        let score = try timingScore()
        let otherScore = try timingScore()
        defer { BackingSession.forgetLastTrack(for: score.id) }
        let first = BackingTrack(name: "첫 번째", source: .youtube("M7lc1UVf-VE"))
        var second = BackingTrack(name: "두 번째", source: .youtube("M7lc1UVf-VE"))
        try BackingStore(score: score).save([first, second])
        let session = BackingSession(score: score)
        try session.select(second)
        let original = second
        second.cues = [2, 8]
        second.order = score.slices.map(\.id)
        try session.save(second)
        session.seek(5)
        try session.rename(original, to: "  합주  ")
        second.name = "합주"
        XCTAssertEqual(session.active, second)
        XCTAssertEqual(session.seconds, 5)
        XCTAssertThrowsError(try session.rename(second, to: " \n "))
        let restored = BackingSession(score: score)
        XCTAssertEqual(restored.orderedTracks, [second, first])
        XCTAssertNil(restored.active)
        XCTAssertNil(BackingSession(score: otherScore).lastTrackID)
        try restored.remove(second)
        XCTAssertNil(BackingSession(score: score).lastTrackID)
        XCTAssertThrowsError(try restored.rename(second, to: "삭제 후"))
        XCTAssertEqual(try restored.store.load(), [first])
    }

    func testActiveReplacementRevalidatesSameIDTimingAndLegacyTransitions() throws {
        let score = try timingScore()
        let session = BackingSession(score: score)
        defer { session.disconnect() }
        var timing = RowTiming(score: score)
        try timing.mark(visit: 2, at: 8)
        var track = BackingTrack(name: "Replacement", source: .youtube("M7lc1UVf-VE"))
        track.rowTiming = timing
        track.cues = [3, 6]
        track.order = score.slices.map(\.id)
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.seek(9)
        XCTAssertEqual(session.page, 1)

        var changed = score
        changed.slices.swapAt(0, 1)
        track.rowTiming = RowTiming(score: changed)
        try session.save(track)
        session.seek(20)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.timingWarning, BackingError.stale.localizedDescription)
        session.seek(5)
        XCTAssertFalse(session.canRecordNextTurn(pageCount: 3))
        session.recordNextTurn(pageCount: 3, wide: false)
        XCTAssertFalse(session.recording)

        try session.useLegacyTiming()
        session.seek(7)
        XCTAssertEqual(session.page, 2)
        XCTAssertNil(session.timingWarning)
        XCTAssertThrowsError(try session.startResponsiveTiming())

        track.rowTiming = timing
        track.prefersLegacyTiming = false
        track.linked = true
        try session.save(track)
        session.seek(9)
        XCTAssertEqual(session.page, 1)
        XCTAssertNil(session.timingWarning)
        session.turn(to: 0, wide: false)
        XCTAssertEqual(session.seconds, 0)

        track.order = []
        track.prefersLegacyTiming = true
        try session.save(track)
        session.seek(20)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.timingWarning, BackingError.stale.localizedDescription)

        session.disconnect()
        session.update(time: 20, length: 30, running: true)
        XCTAssertEqual(session.seconds, 0)
        XCTAssertNil(session.timingWarning)
        try session.select(BackingTrack(name: "Unrecorded", source: .youtube("M7lc1UVf-VE")))
        session.configure(entries: [0, 2, 4], retained: [0, 0, 0], responsive: true)
        session.seek(9)
        XCTAssertEqual(session.page, 0)
        XCTAssertNil(session.timingWarning)
    }

    func testPlaybackTaskDoesNotRetainSessionAfterReleaseOrDisconnect() throws {
        let score = try timingScore()
        for disconnect in [false, true] {
            weak var released: BackingSession?
            try autoreleasepool {
                let session = BackingSession(score: score)
                released = session
                var track = BackingTrack(name: "Release", source: .youtube("M7lc1UVf-VE"))
                track.mediaDuration = 60
                try session.select(track)
                session.configure(entries: [0], retained: [0], responsive: true)
                session.togglePlay()
                XCTAssertTrue(session.playing)
                if disconnect { session.disconnect() }
            }
            XCTAssertNil(released)
        }
    }
}
