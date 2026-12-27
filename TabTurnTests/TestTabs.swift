import Foundation

/// Two short pieces written for these tests, as Guitar Pro files.
enum TestTabs {
    /// Version 8: a bass and a singer whose words have a rhythm of their own, over bars in which the bass rests.
    static let song = data("""
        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
        BgCBAQAAbRUAAAAA
        """)
    /// Version 5.1 and 5.0: endings, a triplet, a tie, a dead note, words, and a slower tempo in the last bar.
    static let bass51 = data("""
        GEZJQ0hJRVIgR1VJVEFSIFBSTyB2NS4xMAAAAAAAABIAAAARQWxvbmcgdGhlIFJpdmVyIDUBAAAAAAYAAAAFU2Vnbm8BAAAAAAEAAAAAAQAAAAABAAAAAAEAAAAAAQAAAAAAAAAAAQAA
        AAIAAAAcAAAAcmktdmVyIHJ1bnMgW3NvZnRdIGJ5K21lIG5vdwEAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAEAAAAAAAAAZAAAAAAAAAAAAAAAAAAAAAAAANIAAAApAQAACgAAAAoAAAAP
        AAAACgAAAGQAAAD/AQgAAAAHJXRpdGxlJQsAAAAKJXN1YnRpdGxlJQkAAAAIJWFydGlzdCUIAAAAByVhbGJ1bSURAAAAEFdvcmRzIGJ5ICV3b3JkcyURAAAAEE11c2ljIGJ5ICVtdXNp
        YyUeAAAAHVdvcmRzICYgTXVzaWMgYnkgJVdPUkRTTVVTSUMlFgAAABVDb3B5cmlnaHQgJWNvcHlyaWdodCU2AAAANUFsbCBSaWdodHMgUmVzZXJ2ZWQgLSBJbnRlcm5hdGlvbmFsIENv
        cHlyaWdodCBTZWN1cmVkDQAAAAxQYWdlICVOJS8lUCUJAAAACE1vZGVyYXRlWgAAAAAAAAAAACEAAAANCAAAAAAAACEAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkA
        AAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAAP////8NCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAA
        ABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAA
        AAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAAP////8NCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAAN
        CAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkA
        AAANCAAAAAAAABkAAAANCAAAAAAAAP////8NCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAA
        ABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAA
        AAAAAP////8NCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAABkAAAANCAAAAAAAAP//////////////////////
        ////////////////////////////AAAAAAUAAAABAAAAQwQEAAACAgICAAAABAAAABgCAQAAEAIAAAEDAgICAgAAAAgEQmFzcwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAQAAAArAAAAJgAAACEAAAAcAAAAAAAAAAAAAAAAAAAAAQAAAAEAAAACAAAAGAAAAAAAAAD/AAAAQwAAAAAMAAAADAAAAGQAAAAAAAAAAAAAAAAAAAD/////////////////////
        AAAAAAEAAAAAAQAAAAAAAQAAAEAC/gAAAAAAAAAABgAAAAABCCABAwAAAAABCCABAwAAAEACAQAAAAABECABBQAAAAAAECABBQAAAAAAECACAAAAAAAAAAAAAwAAAAEAECABAwAAAAAB
        ICABAgAAAAD/ECABAwAAAAAAAAAACQAAACABAwAAAAggAQEAAAAgAQMAAAAQIAEAAAAAIAEDAAAAECABAgAAAAAAQCABBQAAAAAAICADAAAAAAACCCABAAAAAAACCCABAQAAAAACCCAB
        AgAAAAACCCABAwAAAAAAAAAAAwAAAAAACCABAwAAABAA//////////////////////////////8BAAAAADwAAAAAAQD/AQAAAAABAAAAABAgAQwAAABAAgAAAAAAAAAAAA==
        """)
    static let bass50 = data("""
        GEZJQ0hJRVIgR1VJVEFSIFBSTyB2NS4wMAAAAAAAABIAAAARQWxvbmcgdGhlIFJpdmVyIDUBAAAAAAYAAAAFU2Vnbm8BAAAAAAEAAAAAAQAAAAABAAAAAAEAAAAAAQAAAAAAAAAAAQAA
        AAIAAAAcAAAAcmktdmVyIHJ1bnMgW3NvZnRdIGJ5K21lIG5vdwEAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAEAAAAAAAAA0gAAACkBAAAKAAAACgAAAA8AAAAKAAAAZAAAAP8BCAAAAAcl
        dGl0bGUlCwAAAAolc3VidGl0bGUlCQAAAAglYXJ0aXN0JQgAAAAHJWFsYnVtJREAAAAQV29yZHMgYnkgJXdvcmRzJREAAAAQTXVzaWMgYnkgJW11c2ljJR4AAAAdV29yZHMgJiBNdXNp
        YyBieSAlV09SRFNNVVNJQyUWAAAAFUNvcHlyaWdodCAlY29weXJpZ2h0JTYAAAA1QWxsIFJpZ2h0cyBSZXNlcnZlZCAtIEludGVybmF0aW9uYWwgQ29weXJpZ2h0IFNlY3VyZWQNAAAA
        DFBhZ2UgJU4lLyVQJQkAAAAITW9kZXJhdGVaAAAAAAAAAAAhAAAADQgAAAAAAAAhAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAA
        AAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAD/////DQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgA
        AAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAA
        DQgAAAAAAAAZAAAADQgAAAAAAAD/////DQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZ
        AAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAA
        AAD/////DQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgA
        AAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAD/////DQgAAAAAAAAZAAAA
        DQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAAZAAAADQgAAAAAAAD/////////////////////////////////////////////////
        /wAAAAAFAAAAAQAAAEMEBAAAAgICAgAAAAQAAAAYAgEAABACAAABAwICAgIAAAAIBEJhc3MAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAKwAAACYAAAAhAAAA
        HAAAAAAAAAAAAAAAAAAAAAEAAAABAAAAAgAAABgAAAAAAAAA/wAAAEMAAAAADAAAAAwAAABkAAAAAAAAAAAAAAAAAAAA//////////////////8AAAABAAAAQAL+AAAAAAAAAAAGAAAA
        AAEIIAEDAAAAAAEIIAEDAAAAQAIBAAAAAAEQIAEFAAAAAAAQIAEFAAAAAAAQIAIAAAAAAAAAAAADAAAAAQAQIAEDAAAAAAEgIAECAAAAAP8QIAEDAAAAAAAAAAAJAAAAIAEDAAAACCAB
        AQAAACABAwAAABAgAQAAAAAgAQMAAAAQIAECAAAAAABAIAEFAAAAAAAgIAMAAAAAAAIIIAEAAAAAAAIIIAEBAAAAAAIIIAECAAAAAAIIIAEDAAAAAAAAAAADAAAAAAAIIAEDAAAAEAD/
        //////////////////8AAP///////wEAAAAAPAAAAAAA/xAgAQwAAABAAgAAAAAAAAAAAA==
        """)

    private static func data(_ text: String) -> Data { Data(base64Encoded: text, options: .ignoreUnknownCharacters)! }

    /// A recording of nothing, to play along with.
    static func silence(seconds: Int) -> Data {
        let frames = 8_000 * seconds
        func little(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let parts: [Data] = [Data("RIFF".utf8), little(36 + frames, 4), Data("WAVEfmt ".utf8), little(16, 4), little(1, 2), little(1, 2),
                             little(8_000, 4), little(8_000, 4), little(1, 2), little(8, 2), Data("data".utf8), little(frames, 4), Data(repeating: 128, count: frames)]
        return parts.reduce(Data(), +)
    }

    /// A version 5.1 file of one track, with a change of tempo on each of 16 beats in every bar.
    static func restless(bars: Int) -> Data {
        func int(_ value: Int32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func zeros(_ count: Int) -> Data { Data(count: count) }
        let tempo = bass51.range(of: int(90))!.lowerBound, empty = zeros(5)
        var file = Data(bass51[bass51.startIndex..<tempo + 4 + 1 + 5 + 64 * 12 + 19 * 2 + 4]) + int(Int32(bars)) + int(1)
        file += zeros(3 + 4 * (bars - 1))
        file += zeros(1 + 1 + 41) + int(4)
        for pitch in [43, 38, 33, 28, 0, 0, 0] { file += int(Int32(pitch)) }
        file += zeros(4) + int(1) + zeros(45 + 16 + 4) + empty + empty + zeros(1)
        func beat(_ tempo: Int32) -> Data {
            Data([0x10, 2]) + zeros(17) + Data(repeating: 0xFF, count: 6) + empty + int(tempo) + zeros(4) + empty + empty + zeros(3)
        }
        let line = int(16) + (0..<16).reduce(Data()) { $0 + beat($1 % 2 == 0 ? 100 : 120) } + int(0) + zeros(1)
        for _ in 0..<bars { file += line }
        return file
    }

    /// A version 7 archive without compression, around the given score.
    static func archive(_ score: String, claiming size: UInt32? = nil) -> Data {
        let name = Data("Content/score.gpif".utf8), body = Data(score.utf8), size = size ?? UInt32(body.count)
        func little(_ value: UInt32, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }) }
        let shared = little(20, 2) + little(0, 2) + little(0, 2) + little(0, 4) + little(0, 4) + little(UInt32(body.count), 4) + little(size, 4) + little(UInt32(name.count), 2) + little(0, 2)
        let local = little(0x0403_4B50, 4) + shared + name + body
        let central = little(0x0201_4B50, 4) + little(20, 2) + shared + little(0, 2) + little(0, 2) + little(0, 2) + little(0, 4) + little(0, 4) + name
        return local + central + little(0x0605_4B50, 4) + little(0, 4) + little(1, 2) + little(1, 2) + little(UInt32(central.count), 4) + little(UInt32(local.count), 4) + little(0, 2)
    }

    /// One bar with one beat, named as often as asked.
    static func score(tuning: String, drums: Bool = false, repeats: Int = 1, directions: String = "", title: String = "One",
                      tracks: Int = 1, beats: Int = 1, notes: Int = 1, tempo: String = "", more: String = "", signs: [String]? = nil) -> String {
        func named(_ count: Int) -> String { Array(repeating: "0", count: count).joined(separator: " ") }
        return """
        <GPIF><Score><Title>\(title)</Title></Score><MasterTrack><Tracks>0</Tracks><Automations>\(tempo)</Automations></MasterTrack>
        <Tracks>\(String(repeating: "<Track id=\"0\"><Name>Part</Name>\(drums ? "<InstrumentSet><Type>drumKit</Type></InstrumentSet>" : "")<Staves><Staff><Properties><Property name=\"Tuning\"><Pitches>\(tuning)</Pitches></Property></Properties></Staff></Staves></Track>", count: tracks))</Tracks>
        <MasterBars>\((signs ?? Array(repeating: directions, count: repeats)).map { "<MasterBar><Time>4/4</Time>\($0)<Bars>\(named(tracks))</Bars></MasterBar>" }.joined())</MasterBars>
        <Bars><Bar id="0"><Voices>0 -1 -1 -1</Voices></Bar></Bars><Voices><Voice id="0"><Beats>\(named(beats))</Beats></Voice></Voices>
        <Beats><Beat id="0"><Rhythm ref="0"/><Notes>\(named(notes))</Notes></Beat></Beats>\(more)
        <Notes><Note id="0"><Properties><Property name="String"><String>1</String></Property><Property name="Fret"><Fret>3</Fret></Property></Properties></Note></Notes>
        <Rhythms><Rhythm id="0"><NoteValue>Whole</NoteValue></Rhythm></Rhythms></GPIF>
        """
    }
}
