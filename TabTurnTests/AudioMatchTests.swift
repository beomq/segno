import AVFoundation
import XCTest
@testable import TabTurn

@MainActor
final class AudioMatchTests: XCTestCase {
    private func score(_ counts: [Int] = [4, 5, 4, 3]) throws -> SavedScore {
        let rows = counts.enumerated().map { i, count in
            var row = ScoreSlice(page: i + 1)
            row.estimatedMeasures = count
            return row
        }
        let score = SavedScore(title: "녹음과 악보", slices: rows)
        let folder = score.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return score
    }

    /// Original synthesized notes, not a recording of a published work.
    private func makeAudio(periods: [Double], intro: Double = 1.27, tail: Double = 0.4,
                           rate: Double = 16000, channels: UInt32 = 1,
                           silent: Bool = false, subdivisions: Bool = false,
                           clicks: Int = 0, aac: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + (aac ? ".m4a" : ".wav"))
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let lead = Double(clicks) * periods[0]
        let length = AVAudioFrameCount((intro + lead + periods.reduce(0, +) + tail) * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length))
        buffer.frameLength = length
        let data = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<Int(channels) { data[channel].initialize(repeating: 0, count: Int(length)) }
        var cursor = intro
        for _ in 0..<clicks {
            let start = Int(cursor * rate)
            for index in 0..<Int(rate * 0.035) {
                let t = Double(index) / rate
                data[0][start + index] = Float(0.6 * exp(-t * 95) * sin(t * 2 * .pi * 1600))
            }
            cursor += periods[0]
        }
        for (beat, period) in periods.enumerated() where !silent {
            let strength = beat % 4 == 0 ? 0.75 : (beat % 2 == 0 ? 0.55 : 0.37)
            let frequency = beat % 2 == 0 ? 90.0 : 330.0
            for subdivision in 0..<(subdivisions ? 2 : 1) {
                let start = Int((cursor + period * 0.5 * Double(subdivision)) * rate)
                let gain = subdivision == 0 ? strength : 0.18
                for index in 0..<Int(rate * min(0.16, period * 0.4)) {
                    let time = Double(index) / rate
                    let sample = Float(gain * exp(-time * 24) * sin(time * 2 * .pi * (subdivision == 0 ? frequency : 1760)))
                    data[0][start + index] = sample
                    if channels > 1 { data[1][start + index] = -sample }
                }
            }
            cursor += period
        }
        if aac {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                           AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96000]
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
            return url
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    func testPausedAudioSleepsUntilASeekOrAPlaybackChange() async throws {
        let file = try makeAudio(periods: [1, 1, 1, 1], silent: true)
        let player = AVPlayer(url: file)
        var samples = [Double]()
        let observer = Task {
            await AudioPlaybackObserver.observe(player) {
                if player.currentItem?.status == .readyToPlay {
                    samples.append(player.currentTime().seconds)
                }
                return true
            }
        }
        defer { observer.cancel(); player.pause() }

        func waitForSample(_ matches: (Double) -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !samples.contains(where: matches) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(samples.contains(where: matches), "Missing AVPlayer event, samples = \(samples)")
        }

        try await waitForSample { $0 == 0 }
        try await Task.sleep(for: .milliseconds(200))
        let idle = samples.count
        try await Task.sleep(for: .milliseconds(480))
        XCTAssertEqual(samples.count, idle, "Paused audio must not poll")

        await player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        try await waitForSample { abs($0 - 1) < 0.05 }
        player.play()
        try await waitForSample { $0 > 1.2 }
        player.pause()
        try await Task.sleep(for: .milliseconds(200))
        let paused = samples.count
        try await Task.sleep(for: .milliseconds(480))
        XCTAssertEqual(samples.count, paused, "Pause must stop periodic samples")

        observer.cancel()
        await observer.value
        let cancelled = samples.count
        await player.seek(to: .zero)
        XCTAssertEqual(samples.count, cancelled)
    }

    func testImportWaitsForTheMusicianEvenWithAClearPulseAndOldPreference() async throws {
        let chart = try score()
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        let original = try Data(contentsOf: file)
        let session = BackingSession(score: chart)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: chart.id) }
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "matchNewMR")
        defaults.set(true, forKey: "matchNewMR")
        defer { defaults.set(saved, forKey: "matchNewMR") }
        try await session.addAudio(file)
        let track = try XCTUnwrap(session.active)
        XCTAssertNil(track.rowTiming?.guide)
        XCTAssertNil(track.detectedStart)
        XCTAssertNil(track.audioMatchIssue)
        XCTAssertEqual(try Data(contentsOf: file), original)
        session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
        session.update(time: 19.6, length: 33.67, running: true)
        XCTAssertEqual(session.page, 0)
        XCTAssertTrue(session.startsOnTurn)
    }

    func testReopeningAnAnalyzedMRParksTheOldGridButKeepsHandEnteredTimes() async throws {
        let chart = try score()
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        let session = BackingSession(score: chart)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: chart.id) }
        var track = try await chart.historicMR(file)
        let guide = try XCTUnwrap(track.rowTiming?.guide)
        try track.rowTiming?.mark(visit: 1, at: 7)
        try session.save(track)
        let loaded = try XCTUnwrap(session.store.load().first)
        try session.selectForPlayback(loaded, method: .firstLine)
        session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
        XCTAssertNil(session.active?.rowTiming?.guide)
        XCTAssertEqual(session.method, .screen)
        XCTAssertEqual(session.active?.rowTiming?.times, [1: 7])
        session.seek(28)
        XCTAssertEqual(session.page, 1)
        let reopened = try XCTUnwrap(session.store.load().first)
        XCTAssertEqual(reopened, loaded, "Keep the unmodified legacy take")
        XCTAssertEqual(try session.store.loadTiming()?.rows?.previousGuide, guide)
        XCTAssertEqual(reopened.rowTiming?.times, [1: 7])
        XCTAssertEqual(reopened.id, loaded.id)
        XCTAssertEqual(reopened.source, loaded.source)
    }

    func testCompressedWaltzUsesTheMeterWithoutPrintedBPM() async throws {
        var score = try score()
        score.printedMeter = .quarter(3)
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 48), rate: 44100, aac: true)
        let track = try await score.historicMR(file)
        let timing = try XCTUnwrap(track.rowTiming, "\(String(describing: track.audioMatchIssue))")
        let clock = PlaybackTimeline(timing)
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 1)), 1.27 + 6, accuracy: 0.10)
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 3)), 1.27 + 19.5, accuracy: 0.10)
    }

    func testCountInRequiresIsolatedClicksAndDoesNotDropAPlayedBar() async throws {
        var score = try score()
        score.printedMeter = .quarter(4)
        for clicks in [4, 8] {
            let file = try makeAudio(periods: Array(repeating: 0.5, count: 64), subdivisions: true, clicks: clicks)
            let track = try await score.historicMR(file)
            let timing = try XCTUnwrap(track.rowTiming, "clicks=\(clicks)")
            let start = 1.27 + Double(clicks) / 2
            XCTAssertEqual(try XCTUnwrap(timing.guide?.start), start, accuracy: 0.1)
            XCTAssertEqual(try XCTUnwrap(PlaybackTimeline(timing).time(for: 1)), start + 8, accuracy: 0.1)
        }
        let extraBar = try makeAudio(periods: Array(repeating: 0.5, count: 68), subdivisions: true)
        let other = try await score.historicMR(extraBar)
        XCTAssertNil(other.rowTiming)
        XCTAssertEqual(other.audioMatchIssue, .uncertain)
    }

    func testOffbeatAccentsDoNotShiftAMetronomicChartAfterAQuietOpeningBeat() throws {
        let score = try score()
        var novelty = [Double](repeating: 0, count: 3200)
        for beat in 1..<64 {
            novelty[beat * 50] = beat < 28 ? 1 : 0.20
            novelty[beat * 50 + 25] = beat < 28 ? 0.17 : 1
        }
        let pulse = AudioPulse(novelty: novelty, step: 0.01, origin: 0)
        let (start, match) = try AudioMatch.estimate(pulse, maps: AudioMatch.candidates(for: score))
        XCTAssertEqual(start, 0, accuracy: 0.06)
        for (index, expected) in [0.0, 8, 18, 26].enumerated() {
            XCTAssertEqual(start + match.offsets[index], expected, accuracy: 0.06)
        }
    }

    func testMissingRepeatCannotUseASlowerPulseAgainstTheTwoBarPattern() throws {
        // Six repetitions of a two-bar phrase, quarter note = 120.
        // Omitting a four-bar repeat would also fit the file length at 80 BPM.
        let accents = [1, 0.18, 0.40, 0.23, 0.53, 0.27, 0.40, 0.18]
        var novelty = [Double](repeating: 0, count: 2400)
        for eighth in 0..<96 {
            let displacement = (eighth / 8).isMultiple(of: 2) ? 0 : 3
            novelty[eighth * 25 + 2] = accents[(eighth + displacement) % 8]
        }
        let pulse = AudioPulse(novelty: novelty, step: 0.01, origin: 0)
        let complete = try score([4, 4, 4])
        let (_, match) = try AudioMatch.estimate(pulse, maps: AudioMatch.candidates(for: complete))
        XCTAssertEqual(match.offsets, [0, 8, 16, 24])
        let missing = try score([4, 4])
        XCTAssertThrowsError(try AudioMatch.estimate(pulse, maps: AudioMatch.candidates(for: missing))) {
            XCTAssertEqual($0 as? AudioMatchError, .uncertain)
        }
    }

    func testExtraSustainedMusicPastTheEndIsNotSilence() throws {
        let maps = AudioMatch.candidates(for: try score([4, 4, 4]))
        var novelty = [Double](repeating: 0, count: 2700)
        for i in 0..<48 { novelty[i * 50 + 2] = 1 }
        var pulse = AudioPulse(novelty: novelty, step: 0.01, origin: 0,
                               power: Array(repeating: 1, count: 2400) + Array(repeating: 0, count: 300))
        XCTAssertNoThrow(try AudioMatch.estimate(pulse, maps: maps))
        pulse.power = Array(repeating: 1, count: novelty.count)
        XCTAssertThrowsError(try AudioMatch.estimate(pulse, maps: maps)) {
            XCTAssertEqual($0 as? AudioMatchError, .uncertain)
        }
    }

    func testVeryShortChartAndUnsupportedMetersKeepPlayableManualAudio() async throws {
        var score = try score([1, 1])
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 8))
        let short = try await score.historicMR(file)
        XCTAssertNil(short.rowTiming)
        XCTAssertEqual(short.audioMatchIssue, .uncertain)
        score.printedMeter = .unsupported
        let other = try await score.historicMR(file)
        XCTAssertEqual(other.audioMatchIssue, .meter)
        XCTAssertNil(other.rowTiming)
        XCTAssertGreaterThan(other.mediaDuration ?? 0, 4)
    }

    func testExplicitTwoBeatMeterKeepsRealTempoChanges() async throws {
        var score = try score([8, 10, 8, 6])
        score.printedMeter = .quarter(2)
        let periods = Array(repeating: 0.48, count: 32) + Array(repeating: 0.52, count: 32)
        let file = try makeAudio(periods: periods, subdivisions: true)
        let track = try await score.historicMR(file)
        let clock = PlaybackTimeline(try XCTUnwrap(track.rowTiming))
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 1)), 1.27 + 16 * 0.48, accuracy: 0.10)
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 2)), 1.27 + 32 * 0.48 + 4 * 0.52, accuracy: 0.10)
    }

    func testWaltzWithTempoDriftRequiresEvidenceForTheMeter() async throws {
        var score = try score()
        let periods = Array(repeating: 0.48, count: 24) + Array(repeating: 0.52, count: 24)
        let file = try makeAudio(periods: periods)
        let withoutMeter = score
        let unknown = try await withoutMeter.historicMR(file)
        XCTAssertNil(unknown.rowTiming?.guide)
        XCTAssertEqual(unknown.audioMatchIssue, .uncertain)
        score.printedMeter = .quarter(3)
        let identified = try await score.historicMR(file)
        let clock = PlaybackTimeline(try XCTUnwrap(identified.rowTiming))
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 1)), 1.27 + 12 * 0.48, accuracy: 0.10)
        XCTAssertEqual(try XCTUnwrap(clock.time(for: 2)), 1.27 + 24 * 0.48 + 3 * 0.52, accuracy: 0.10)
        let steady = try makeAudio(periods: Array(repeating: 0.5, count: 48))
        let withoutSignature = try await withoutMeter.historicMR(steady)
        let steadyClock = PlaybackTimeline(try XCTUnwrap(withoutSignature.rowTiming))
        XCTAssertEqual(try XCTUnwrap(steadyClock.time(for: 1)), 1.27 + 6, accuracy: 0.10)
    }

    func testLegacyMRGridCanStillBeDecodedAndInspectedAfterReflow() async throws {
        let score = try score()
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        let session = BackingSession(score: score)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: score.id) }
        let archived = try await score.historicMR(file)
        try session.save(archived)
        try session.select(archived)
        XCTAssertFalse(session.playing)
        let timing = try XCTUnwrap(session.active?.rowTiming)
        XCTAssertEqual(try XCTUnwrap(timing.guide?.start), 1.27, accuracy: 0.08)
        XCTAssertTrue(timing.times.isEmpty)
        XCTAssertEqual(try session.store.load().first?.rowTiming, timing)
        let clock = PlaybackTimeline(timing)
        for (line, expected) in [0.0, 9.27, 19.27, 27.27].enumerated() {
            XCTAssertEqual(try XCTUnwrap(clock.time(for: line)), expected, accuracy: 0.10)
        }
        session.configure(entries: [0, 2], retained: [0, 0], responsive: true)
        session.update(time: 9.5, length: 33.67, running: true)
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.highlightedVisit, 1)
        session.configure(entries: [0, 1, 2, 3], retained: [0, 0, 0, 0], responsive: true)
        XCTAssertEqual(session.page, 1)
        session.update(time: 19.5, length: 33.67, running: true)
        XCTAssertEqual(session.page, 2)
        session.seek(0.1)
        XCTAssertNil(session.highlightedVisit)
    }

    func testBeatPositionsFollowAChangingTempoInsteadOfDividingFileDuration() async throws {
        let score = try score()
        let periods = Array(repeating: 0.48, count: 32) + Array(repeating: 0.52, count: 32)
        let file = try makeAudio(periods: periods, intro: 0.83, tail: 2.2, rate: 44100,
                                 channels: 2, subdivisions: true)
        let track = try await score.historicMR(file)
        let timing = try XCTUnwrap(track.rowTiming)
        let clock = PlaybackTimeline(timing)
        for (line, beat) in [0, 16, 36, 52].enumerated() where line > 0 {
            let expected = 0.83 + periods.prefix(beat).reduce(0, +)
            XCTAssertEqual(try XCTUnwrap(clock.time(for: line)), expected, accuracy: 0.12)
        }
    }

    func testSilenceAndMissingBarsDoNotCreateFictitiousTimings() async throws {
        var score = try score()
        let silent = try makeAudio(periods: Array(repeating: 0.5, count: 64), silent: true)
        let silentTrack = try await score.historicMR(silent)
        XCTAssertNil(silentTrack.rowTiming?.guide)
        XCTAssertNil(silentTrack.detectedStart)
        let rhythm = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        score.slices[1].estimatedMeasures = nil
        let unsupported = try await score.historicMR(rhythm)
        XCTAssertNil(unsupported.rowTiming?.guide)
        XCTAssertEqual(unsupported.suggestedStart, 1.27, accuracy: 0.03)
    }

    func testFirstSoundSkipsQuietLeadInAndShortClicksWithoutInventingTempo() async throws {
        var chart = try score()
        chart.slices[1].estimatedMeasures = nil
        let store = BackingStore(score: chart)
        let periods = Array(repeating: 0.5, count: 16)
        for (clicks, compressed) in [(0, false), (4, true)] {
            let url = try makeAudio(periods: periods, intro: 1.27, rate: 44100, channels: 2,
                                    clicks: clicks, aac: compressed)
            let track = try await chart.historicMR(url)
            XCTAssertNil(track.rowTiming)
            XCTAssertEqual(track.suggestedStart, 1.27 + Double(clicks) / 2, accuracy: 0.05)
            let decoded = try JSONDecoder().decode(BackingTrack.self, from: JSONEncoder().encode(track))
            XCTAssertEqual(decoded.detectedStart, track.detectedStart)
            let skipped = try await store.importAudio(url)
            XCTAssertNil(skipped.detectedStart)
            XCTAssertEqual(skipped.suggestedStart, 0)
        }
    }

    func testShortDecoderBuffersAtHighRateDoNotEndTheOpeningScan() async throws {
        let url = try makeAudio(periods: [0.5, 0.5], intro: 2.345, rate: 96000)
        let start = try await AudioPulse.firstSound(in: url)
        XCTAssertEqual(try XCTUnwrap(start), 2.345, accuracy: 0.015)
    }

    func testOnlyAnExplicitStartCanOverrideTheMediaOriginForAnUntimedTrack() async throws {
        var chart = try score()
        chart.slices[1].estimatedMeasures = nil
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 24), intro: 1.5)
        let session = BackingSession(score: chart)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: chart.id) }
        var archived = try await chart.historicMR(file)
        archived.method = .firstLine
        try session.save(archived)
        try session.select(archived)
        session.configure(entries: [0, 2], retained: [0, 0], responsive: true)
        session.seek(1)
        XCTAssertTrue(session.canFinishFirstLine)
        XCTAssertNil(session.active?.rowTiming)
        session.seek(4.5)
        XCTAssertTrue(session.canFinishFirstLine)
        session.finishFirstLine()
        let timing = try XCTUnwrap(try session.store.loadTiming()?.rows)
        XCTAssertEqual(try XCTUnwrap(timing.guide?.start), 0, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(timing.time(for: 1)), 4.5, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(PlaybackTimeline(timing).time(for: 2)), 9, accuracy: 0.03)
        XCTAssertEqual(session.seconds, 4.5, accuracy: 0.01)
        XCTAssertEqual(session.highlightedVisit, 1)
    }

    func testNoNetworkPlayerBeforeAgreementAndNoVideoAsAnalysisInput() async throws {
        let score = try score()
        let session = BackingSession(score: score)
        let key = "youTubePrivacyV1"
        let old = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(false, forKey: key)
        defer {
            session.disconnect()
            UserDefaults.standard.set(old, forKey: key)
            BackingSession.forgetLastTrack(for: score.id)
        }
        XCTAssertThrowsError(try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "보류"))
        XCTAssertTrue(session.tracks.isEmpty)
        let video = BackingTrack(name: "영상", source: .youtube("M7lc1UVf-VE"))
        try session.select(video)
        session.startVideoSetup()
        XCTAssertNil(session.video)
        do {
            _ = try await AudioMatch.analyze(video, for: score)
            XCTFail("A video cannot supply audio samples")
        } catch AudioMatchError.unreadable {}
    }

    func testCorrectionsAnchorTheMeasuredGridAndAreIndependentOfStartOffset() throws {
        let score = try score()
        var timing = RowTiming(score: score)
        let grid = AudioMatch(offsets: [0, 8, 18, 27, 34], bpm: 115)
        try timing.enable(.audio(grid), from: 1, score: score)
        try timing.mark(visit: 2, at: 21)
        let timeline = PlaybackTimeline(timing)
        XCTAssertEqual(try XCTUnwrap(timeline.time(for: 1)), 1 + 20 * 8.0 / 18, accuracy: 0.001)
        XCTAssertEqual(timeline.time(for: 3), 30)
        try timing.enable(.audio(grid), from: 3, score: score)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 1), 11)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 21)
        XCTAssertThrowsError(try timing.enable(.audio(grid), from: 21, score: score))
        XCTAssertEqual(try JSONDecoder().decode(RowTiming.self, from: JSONEncoder().encode(timing)), timing)
        timing.disableAutomatic()
        XCTAssertEqual(timing.times, [2: 21])
    }

    func testInvalidGridsAndCustomSpeedWithoutBarCountsAreRejected() throws {
        var score = try score()
        var timing = RowTiming(score: score)
        for offsets in [[0.0, 8, 9], [0, 2, 1, 3, 5], [0, 1, .infinity, 3, 4], [1, 2, 3, 4, 5]] {
            XCTAssertThrowsError(try timing.enable(.audio(.init(offsets: offsets, bpm: 90)), from: 0, score: score))
        }
        let custom = AutomaticTiming.Basis.custom(PrintedTempo(bpm: 120, beatsPerMeasure: 3))
        try timing.enable(custom, from: 1.6, score: score)
        XCTAssertEqual(PlaybackTimeline(timing).time(for: 2), 15.1)
        score.slices[1].estimatedMeasures = nil
        XCTAssertThrowsError(try timing.enable(custom, from: 0, score: score))
        XCTAssertThrowsError(try timing.enable(.custom(.init(bpm: 0, beatsPerMeasure: 4)), from: 0, score: score))
    }

    func testOnlyExplicitReuseTransfersAnUncorrectedLocalGridAndNotTheMR() throws {
        let score = try score()
        let setup = TimingSetup(score: score, duration: 38)
        var mr = BackingTrack(name: "같은 녹음", source: .audio("m4a"))
        let match = AudioMatch(offsets: [0, 8, 18, 25.5, 32], bpm: 120)
        try setup.apply(.audio(match), start: 0.4, to: &mr)
        var video = BackingTrack(name: "유튜브", source: .youtube("M7lc1UVf-VE"))
        let original = video
        XCTAssertTrue(setup.canUseMR(mr, for: video))
        XCTAssertFalse(setup.canUseMR(video, for: video))
        XCTAssertNil(video.rowTiming)
        try setup.copyMR(mr, to: &video)
        XCTAssertEqual(video.source, original.source)
        XCTAssertEqual(video.name, original.name)
        XCTAssertEqual(video.id, original.id)
        XCTAssertNil(video.audioURL(in: score.url))
        try setup.moveStart(3, in: &video)
        XCTAssertEqual(PlaybackTimeline(video.rowTiming).time(for: 2), 21)
        XCTAssertEqual(PlaybackTimeline(mr.rowTiming).time(for: 2), 18.4)
        let preserved = video
        XCTAssertThrowsError(try setup.moveStart(31, in: &video))
        XCTAssertEqual(video, preserved)
        try mr.rowTiming?.mark(visit: 2, at: 19)
        XCTAssertFalse(setup.canUseMR(mr, for: video))
        XCTAssertThrowsError(try setup.copyMR(mr, to: &video))
        XCTAssertEqual(video, preserved)
    }

    func testAudioDraftCanBeCancelledAndOnlyAdjustedMarkersSurviveDisabling() throws {
        let score = try score()
        let session = BackingSession(score: score)
        defer { session.disconnect(); BackingSession.forgetLastTrack(for: score.id) }
        let track = BackingTrack(name: "클립", source: .youtube("M7lc1UVf-VE"))
        try session.save(track)
        try session.select(track)
        session.configure(entries: [0, 2], retained: [0, 0], responsive: true)
        var draft = track
        let setup = TimingSetup(score: score, duration: 60)
        try setup.apply(.custom(.init(bpm: 120, beatsPerMeasure: 4)), start: 0, to: &draft)
        let timing = try XCTUnwrap(draft.rowTiming)
        XCTAssertEqual(session.editingTimes(for: timing), [1: 8, 2: 18, 3: 26])
        XCTAssertEqual(session.active, track)
        XCTAssertEqual(try session.store.load().first, track)
        try draft.rowTiming?.mark(visit: 2, at: 20)
        try setup.moveStart(2, in: &draft)
        try session.save(draft)
        try setup.choose(.screen, for: &draft)
        try session.saveEdits(draft)
        XCTAssertEqual(try session.store.load().first?.rowTiming?.times, [2: 20])
    }

    func testBothArrangementsIncludeEveryRepeatAndMeterChangeAtTheRecordedPace() async throws {
        for song in Song.allCases {
            var score = try score()
            score.arrangement = song
            let map = BeatMap(song: song)
            let period = 60 / Double(song.printedBPM + 3)
            let file = try makeAudio(periods: Array(repeating: period, count: map.end), intro: 2.32, rate: 8000)
            let track = try await score.historicMR(file)
            let timing = try XCTUnwrap(track.rowTiming)
            let clock = PlaybackTimeline(timing)
            for (row, beat) in map.starts.enumerated() where row > 0 {
                XCTAssertEqual(try XCTUnwrap(clock.time(for: row)), 2.32 + period * Double(beat), accuracy: 0.1)
            }
        }
    }

    func testDisabledAnalysisPreservesTheOriginalAndReanalysisIsAnUnsavedDraft() async throws {
        let score = try score()
        let source = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        let original = try Data(contentsOf: source)
        let store = BackingStore(score: score)
        let plain = try await store.importAudio(source)
        XCTAssertNil(plain.rowTiming)
        XCTAssertNil(plain.audioMatchIssue)
        try store.save([plain])
        let result = try await AudioMatch.analyze(plain, for: score)
        XCTAssertNotNil(result.guide)
        XCTAssertEqual(try store.load(), [plain])
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testCancellationRemovesOnlyThePendingCopy() async throws {
        let score = try score()
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 64))
        let session = BackingSession(score: score)
        let task = Task { try await session.addAudio(file) }
        task.cancel()
        do { try await task.value; XCTFail("Cancelled import saved a track") }
        catch is CancellationError {}
        XCTAssertNil(session.active)
        XCTAssertTrue(try session.store.load().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: session.store.folder.path).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testPrintedScoreRejectsTruncatedMusicAndNonRhythmicNoise() async throws {
        var score = try score()
        score.printedTempo = PrintedTempo(bpm: 120, beatsPerMeasure: 4)
        let file = try makeAudio(periods: Array(repeating: 0.5, count: 48))
        let track = try await score.historicMR(file)
        XCTAssertNil(track.rowTiming)
        XCTAssertEqual(track.audioMatchIssue, .uncertain)
        var seed: UInt64 = 91
        let noise = (0..<3200).map { _ -> Double in
            seed = seed &* 6364136223846793005 &+ 1
            return Double(seed >> 32) / Double(UInt32.max)
        }
        XCTAssertThrowsError(try AudioMatch.estimate(
            AudioPulse(novelty: noise, step: 0.01, origin: 0), maps: AudioMatch.candidates(for: score)))
    }
}
