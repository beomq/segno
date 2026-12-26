import XCTest
@testable import TabTurn

final class TabFileTests: XCTestCase {
    func testAVersionEightFileGivesItsNotesAndTheWordsOfTheSinger() throws {
        let tune = try TabFile.read(TestTabs.song)
        XCTAssertEqual(tune.title, "강을 따라")
        XCTAssertEqual(tune.tracks.map(\.name), ["Bass", "노래"])
        XCTAssertEqual(tune.tracks[0].tuning, [28, 33, 38, 43])
        XCTAssertEqual(tune.bars.count, 12)
        XCTAssertEqual(tune.tempos, [.init(bar: 0, place: 0, value: 92)])
        XCTAssertTrue(tune.tracks[0].bars[0].allSatisfy(\.isRest))
        let third = tune.tracks[0].bars[2]
        XCTAssertEqual(third.map(\.value), [8, 8, 8, 8, 4, 4])
        XCTAssertEqual(third[0].notes, [.init(string: 1, fret: 3, tied: false, dead: false)])
        XCTAssertEqual(tune.tracks[0].bars[10][0].tuplet, .init(notes: 3, inTimeOf: 2))
        XCTAssertEqual(tune.tracks[1].bars[1].map { $0.words.first ?? "" }, ["", "어", "디", "로", "가", "는", "지", ""])
        XCTAssertEqual(tune.tracks[1].syllables, 67)
        XCTAssertEqual(tune.firstPlayable, 0)
        XCTAssertFalse(tune.tracks[1].isPlayable, "Words on one placeholder pitch are nothing to play")
        XCTAssertEqual(tune.singer(for: 0), 1)
    }

    func testBothVersionsOfFiveGiveTheSameNotes() throws {
        let tune = try TabFile.read(TestTabs.bass51)
        XCTAssertEqual(try TabFile.read(TestTabs.bass50), tune)
        XCTAssertEqual(tune.title, "Along the River 5")
        XCTAssertEqual(tune.artist, "Segno")
        let bars = tune.tracks[0].bars
        XCTAssertEqual(bars[1].map(\.notes.first?.fret), [3, 3, nil, 5, 5, 5])
        XCTAssertEqual(bars[1].last?.notes.first?.tied, true)
        XCTAssertEqual(bars[2].map(\.dots), [1, 0, 0])
        XCTAssertEqual(bars[3].prefix(3).map(\.length).reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(bars[3][4].notes.first?.dead, true)
        XCTAssertEqual(bars[1].map { $0.words.first ?? "" }, ["ri-", "ver", "", "runs", "by me", ""], "A tied note holds its syllable")
        XCTAssertEqual(tune.bars[4], .init(beats: 3, unit: 4))
        XCTAssertEqual(tune.visits, [.init(bar: 0, pass: 1), .init(bar: 1, pass: 1), .init(bar: 2, pass: 1), .init(bar: 1, pass: 2), .init(bar: 3, pass: 2), .init(bar: 4, pass: 1)])
    }

    func testTheFilesBeatsBecomeSecondsThroughRepeatsAndTempoChanges() throws {
        let tune = try TabFile.read(TestTabs.bass51), clock = TabClock(tune), beat = 60.0 / 90
        XCTAssertEqual(clock.starts.count, 7)
        for visit in 0...5 { XCTAssertEqual(clock.starts[visit], Double(visit) * 4 * beat, accuracy: 1e-9) }
        // One beat at 90, then two at 60.
        XCTAssertEqual(clock.end, clock.starts[5] + beat + 2, accuracy: 1e-9)
        XCTAssertEqual(clock.place(at: clock.starts[5] + beat).part, 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(clock.place(at: clock.starts[5] + beat + 1).part, 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(clock.place(at: clock.starts[3]).visit, 3)
        XCTAssertEqual(clock.place(at: clock.starts[3].nextDown).visit, 2)
        XCTAssertEqual(clock.place(at: -4).visit, 0)
        XCTAssertEqual(clock.place(at: 9999).visit, 5)
        XCTAssertLessThan(clock.place(at: 9999).part, 1)
    }

    func testOneTapCarriesTheTempoOfTheFileAndMoreTapsCorrectIt() throws {
        var tune = TabTune()
        tune.bars = Array(repeating: .init(), count: 40)
        tune.tempos = [.init(bar: 0, place: 0, value: 120), .init(bar: 30, place: 0.5, value: 60)]
        let file = TabClock(tune)
        XCTAssertNil(file.fitted(to: [:]))
        XCTAssertNil(file.fitted(to: [40: 3]), "The end is no bar")

        let one = try XCTUnwrap(file.fitted(to: [15: 42.5]))
        for bar in 0...40 { XCTAssertEqual(one.starts[bar], file.starts[bar] + 12.5, accuracy: 1e-9) }
        XCTAssertEqual(one.place(at: one.starts[30] + 1).part, 0.5, accuracy: 1e-9, "The tempo change inside a bar comes along")

        let early = try XCTUnwrap(file.fitted(to: [15: 3]))
        XCTAssertEqual(early.starts[0], -27, accuracy: 1e-9)
        XCTAssertEqual(early.place(at: 0).visit, 13, "A recording may begin in the middle of the piece")

        // Two lines apart a tap that is a little late must not bend the rest of the song.
        let near = try XCTUnwrap(file.fitted(to: [0: 10, 4: 18.4]))
        XCTAssertEqual(near.starts[2], 14.2, accuracy: 1e-9)
        XCTAssertEqual(near.starts[24], 18.4 + 40, accuracy: 1e-9)
        let far = try XCTUnwrap(file.fitted(to: [0: 10, 20: 52]))
        XCTAssertEqual(far.starts[10], 31, accuracy: 1e-9)
        XCTAssertEqual(far.starts[24], 52 + 8 * 1.05, accuracy: 1e-9, "Far apart they show the pace of the recording")
    }

    func testMediaTimeIsDrawnInWithoutSteppingBack() {
        var clock = SteadyClock()
        clock.rest(at: 5)
        var last = 5.0
        for frame in 1...120 {
            let true_ = 5 + Double(frame) / 60
            clock.advance(to: true_ + (frame % 7 < 3 ? -0.08 : 0.05), after: 1.0 / 60, rate: 1)
            XCTAssertGreaterThan(clock.time, last)
            XCTAssertEqual(clock.time, true_, accuracy: 0.1)
            last = clock.time
        }
        clock.advance(to: 2, after: 1.0 / 60, rate: 1)
        XCTAssertEqual(clock.time, 2, "A seek is followed at once")
    }

    func testRepeatsAndEndingsPlayOutAndBrokenOnesEnd() {
        func visits(_ marks: [(start: Bool, times: Int, endings: Set<Int>)]) -> [Int] {
            var tune = TabTune()
            tune.bars = marks.map { .init(startsRepeat: $0.start, repeats: $0.times, endings: $0.endings) }
            return tune.visits.map(\.bar)
        }
        XCTAssertEqual(visits([(false, 0, []), (true, 0, []), (false, 3, []), (false, 0, [])]), [0, 1, 2, 1, 2, 1, 2, 3])
        XCTAssertEqual(visits([(true, 0, []), (false, 3, [1, 2]), (false, 0, [3]), (false, 0, [])]), [0, 1, 0, 1, 0, 2, 3])
        XCTAssertEqual(visits([(false, 2, []), (false, 2, [])]), [0, 0, 1, 1], "A repeat without a start goes back to the last end")
        XCTAssertEqual(visits([(true, 0, []), (false, 0, [])]), [0, 1])
        XCTAssertEqual(visits([(false, 0, [2]), (false, 0, [3])]), [0, 1], "Endings nobody reaches are played as they stand")
        XCTAssertLessThanOrEqual(visits(Array(repeating: (true, 32, []), count: 4096)).count, 4096)
    }

    func testDamagedFilesEndInASentence() {
        var generator = SystemRandomNumberGenerator()
        for original in [TestTabs.song, TestTabs.bass51, TestTabs.bass50] {
            for length in Array(stride(from: 0, to: original.count, by: 37)) + [original.count - 1] { check(original.prefix(length)) }
            for round in 0..<400 {
                var data = original
                for _ in 0...(round % 6) { data[data.startIndex + Int.random(in: 0..<data.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator) }
                check(data)
            }
        }
        for data in [Data(), Data("PK".utf8), Data("hello".utf8), Data(repeating: 0xFF, count: 4096)] {
            XCTAssertThrowsError(try TabFile.read(data)) { XCTAssertEqual($0.localizedDescription, TabFileError.unreadable.localizedDescription) }
        }
    }

    /// Reads it, or refuses it in words. Whatever is read must also be drawn and timed.
    private func check(_ data: Data, line: UInt = #line) {
        do {
            let tune = try TabFile.read(Data(data))
            let track = try XCTUnwrap(tune.firstPlayable, line: line), clock = TabClock(tune)
            XCTAssertTrue(clock.end.isFinite && clock.end > 0, line: line)
            XCTAssertFalse(TabPaper(tune, track: track, words: tune.singer(for: track), width: 390).rows.isEmpty, line: line)
        } catch { XCTAssertTrue(error is TabFileError, "\(error)", line: line) }
    }

    func testHugeClaimsAndHugeFilesAreRefusedAtOnce() {
        func refused(_ data: Data, _ expected: TabFileError, line: UInt = #line) {
            XCTAssertThrowsError(try TabFile.read(data), line: line) { XCTAssertEqual($0.localizedDescription, expected.localizedDescription, line: line) }
        }
        refused(Data(count: TabFile.limit + 1), .tooLarge)
        refused(TestTabs.archive("<GPIF/>", claiming: .max), .tooLarge)
        refused(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", repeats: TabTune.mostBars + 1)), .tooLarge)
        refused(TestTabs.archive(String(repeating: "<a>", count: 100_000)), .unreadable)
        var bars = TestTabs.bass51
        let tempo = bars.range(of: Data([90, 0, 0, 0]))!.lowerBound
        // Tempo, a flag, the key, 64 channels, 19 directions and the reverb stand before the number of bars.
        let count = tempo + 4 + 1 + 5 + 64 * 12 + 38 + 4
        XCTAssertEqual(bars[count], 5)
        bars.replaceSubrange(count..<count + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
        refused(bars, .tooLarge)
    }

    func testJumpsAreNoticedAndPlayedAsWritten() throws {
        func tune(_ directions: String) throws -> TabTune {
            try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", repeats: 2, directions: directions)))
        }
        XCTAssertFalse(try tune("").hasJumps)
        XCTAssertFalse(try tune("<Directions><Target>Segno</Target></Directions>").hasJumps, "A place alone sends nobody there")
        let jumping = try tune("<Directions><Target>Fine</Target><Jump>DaCapoAlFine</Jump></Directions>")
        XCTAssertTrue(jumping.hasJumps)
        XCTAssertEqual(jumping.visits.map(\.bar), [0, 1])

        XCTAssertFalse(try TabFile.read(TestTabs.bass51).hasJumps)
        let tempo = TestTabs.bass51.range(of: Data([90, 0, 0, 0]))!.lowerBound, directions = tempo + 4 + 1 + 5 + 64 * 12
        for (place, expected) in [(0, false), (4, false), (5, true), (18, true)] {
            var file = TestTabs.bass51
            file.replaceSubrange(directions + place * 2..<directions + place * 2 + 2, with: [2, 0])
            XCTAssertEqual(try TabFile.read(file).hasJumps, expected, "\(place)")
        }
    }

    private func assertRefused(_ score: String, _ expected: TabFileError, line: UInt = #line) {
        XCTAssertThrowsError(try TabFile.read(TestTabs.archive(score)), line: line) { XCTAssertEqual($0.localizedDescription, expected.localizedDescription, line: line) }
    }

    func testPitchesNoStringHasAreRefused() throws {
        for pitch in ["9223372036854775807", "-9223372036854775808", "128", "-1"] {
            assertRefused(TestTabs.score(tuning: "28 \(pitch) 38 43"), .unreadable)
        }
        XCTAssertEqual(try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "0 127 38 43"))).tracks[0].tuning, [0, 127, 38, 43])
        var stream = TestTabs.bass51
        let pitch = try XCTUnwrap(stream.range(of: Data([43, 0, 0, 0, 38, 0, 0, 0])))
        stream.replaceSubrange(pitch.lowerBound..<pitch.lowerBound + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
        XCTAssertThrowsError(try TabFile.read(stream)) { XCTAssertEqual($0.localizedDescription, TabFileError.unreadable.localizedDescription) }
    }

    func testAFullBarNamedAgainAndAgainIsRefused() throws {
        assertRefused(TestTabs.score(tuning: "28 33 38 43", repeats: TabTune.mostBars, tracks: 4, beats: 256, notes: 12), .tooLarge)
        assertRefused(TestTabs.score(tuning: "28 33 38 43", tracks: TabTune.mostTracks + 1), .tooLarge)
        // A long piece for a large band is still a piece.
        let band = try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", repeats: 300, tracks: 20, beats: 16, notes: 2)))
        XCTAssertEqual(band.tracks.count, 20)
        XCTAssertEqual(band.tracks[19].bars[299].count, 16)
    }

    func testOnlyElementsThatAreReadCountAndTheyHaveAnEnd() throws {
        assertRefused(TestTabs.score(tuning: "28 33 38 43", more: "<Rhythms>\(String(repeating: "<Rhythm/>", count: 1_000_000))</Rhythms>"), .tooLarge)
        assertRefused(TestTabs.score(tuning: "28 33 38 43", directions: "<Directions>\(String(repeating: "<Jump/>", count: 1025))</Directions>"), .tooLarge)
        let pictures = "<Diagrams>\(String(repeating: "<Diagram><Fret>3</Fret></Diagram>", count: 2000))</Diagrams>"
        XCTAssertEqual(try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", more: pictures))).tracks[0].bars[0][0].notes[0].fret, 3)
        assertRefused(TestTabs.score(tuning: "28 33 38 43", more: String(repeating: "<Diagram>", count: 100) + String(repeating: "</Diagram>", count: 100)), .unreadable)
    }

    /// Looking through the whole list at each change took 80 seconds, one pass takes less than one.
    func testATempoThatChangesOnEveryBeatIsReadInOnePass() throws {
        let file = TestTabs.restless(bars: TabTune.mostBars), clock = ContinuousClock()
        var tune = TabTune()
        let time = try clock.measure { tune = try TabFile.read(file) }
        XCTAssertLessThan(time, .seconds(20))
        XCTAssertEqual(tune.tempos.count, TabTune.mostBars * 16)
        XCTAssertEqual(tune.tempos[17], .init(bar: 1, place: 1.0 / 16, value: 120))
        XCTAssertEqual(TabClock(tune).starts[1], 8 * 0.25 * 0.6 + 8 * 0.25 * 0.5, accuracy: 1e-9)
    }

    func testAPlaceThatIsNoNumberIsRefused() throws {
        func tempo(_ place: String) -> String { "<Automation><Type>Tempo</Type><Bar>0</Bar><Position>\(place)</Position><Value>90 2</Value></Automation>" }
        for place in ["nan", "-nan"] { assertRefused(TestTabs.score(tuning: "28 33 38 43", tempo: tempo(place)), .unreadable) }
        XCTAssertEqual(try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", tempo: tempo("inf")))).tempos, [.init(bar: 0, place: 1, value: 90)])
    }

    func testNamesWithoutAnEndAreCut() throws {
        let long = String(repeating: "la", count: 5000)
        XCTAssertEqual(try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43", title: long))).title.count, 200)
        var track = try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43"))).tracks[0]
        track.sing(long, from: 0, verse: 0)
        XCTAssertEqual(track.bars[0][0].words[0].count, 64)
    }

    func testDrumsAloneAndOlderVersionsAreToldApart() throws {
        XCTAssertEqual(try TabFile.read(TestTabs.archive(TestTabs.score(tuning: "28 33 38 43"))).tracks[0].bars[0][0].notes[0].fret, 3)
        for score in [TestTabs.score(tuning: "0 0 0 0 0 0"), TestTabs.score(tuning: "28 33 38 43", drums: true), TestTabs.score(tuning: "")] {
            XCTAssertThrowsError(try TabFile.read(TestTabs.archive(score))) { XCTAssertEqual($0.localizedDescription, TabFileError.noStrings.localizedDescription) }
        }
        for start in ["\u{18}FICHIER GUITAR PRO v4.06", "\u{18}FICHIER GUITAR PRO v3.00", "BCFZ", "BCFS"] {
            XCTAssertThrowsError(try TabFile.read(Data(start.utf8) + Data(count: 64))) { XCTAssertEqual($0.localizedDescription, TabFileError.older.localizedDescription) }
        }
    }
}
