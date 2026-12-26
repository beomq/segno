import Compression
import Foundation

/// The one entry this app needs from a zip archive. Sizes in the file are claims, never trusted.
enum ZipEntry {
    static let limit = 48 << 20

    static func read(_ name: String, from data: Data) throws -> Data {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ size: Int) throws -> Int {
            guard at >= 0, at + size <= bytes.count else { throw TabFileError.unreadable }
            return (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 65535), by: -1)
                .first(where: { bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4B && bytes[$0 + 2] == 5 && bytes[$0 + 3] == 6 })
        else { throw TabFileError.unreadable }
        var at = try number(end + 16, 4)
        for _ in 0..<(try number(end + 10, 2)) {
            guard try number(at, 4) == 0x0201_4B50 else { throw TabFileError.unreadable }
            let method = try number(at + 10, 2), packed = try number(at + 20, 4), size = try number(at + 24, 4)
            let length = try number(at + 28, 2), extra = try number(at + 30, 2), note = try number(at + 32, 2)
            let local = try number(at + 42, 4)
            guard at + 46 + length <= bytes.count else { throw TabFileError.unreadable }
            if String(decoding: bytes[(at + 46)..<(at + 46 + length)], as: UTF8.self) == name {
                guard size <= limit else { throw TabFileError.tooLarge }
                let from = local + 30 + (try number(local + 26, 2)) + (try number(local + 28, 2))
                guard from >= 0, packed >= 0, from + packed <= bytes.count else { throw TabFileError.unreadable }
                let body = Array(bytes[from..<(from + packed)])
                if method == 0 { return Data(body) }
                guard method == 8, size > 0 else { throw TabFileError.unreadable }
                var out = [UInt8](repeating: 0, count: size)
                let made = compression_decode_buffer(&out, size, body, packed, nil, COMPRESSION_ZLIB)
                guard made == size else { throw TabFileError.unreadable }
                return Data(out)
            }
            at += 46 + length + extra + note
        }
        throw TabFileError.unreadable
    }
}

private final class Element {
    let name: String, attributes: [String: String]
    var text = "", children: [Element] = []
    init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }
    subscript(_ name: String) -> Element? { children.first { $0.name == name } }
    var words: [Int] { text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) } }
    func property(_ name: String) -> Element? { self["Properties"]?.children.first { $0.attributes["name"] == name } }
}

private final class Tree: NSObject, XMLParserDelegate {
    private var open = [Element("", [:])]
    private var count = 0

    static func read(_ data: Data) throws -> Element {
        let tree = Tree(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = tree
        guard parser.parse(), let root = tree.open.first?.children.first else { throw TabFileError.unreadable }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        count += 1
        guard open.count < 64, count < 4_000_000 else { parser.abortParsing(); return }
        let element = Element(name, attributes)
        open[open.count - 1].children.append(element)
        open.append(element)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { open.removeLast() }
    func parser(_ parser: XMLParser, foundCharacters string: String) { open[open.count - 1].text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { open[open.count - 1].text += String(decoding: block, as: UTF8.self) }
}

/// Guitar Pro 7 and 8.
enum GuitarProArchive {
    private static let values = ["Whole": 1, "Half": 2, "Quarter": 4, "Eighth": 8, "16th": 16, "32nd": 32, "64th": 64, "128th": 128]

    static func read(_ data: Data) throws -> TabTune {
        let root = try Tree.read(ZipEntry.read("Content/score.gpif", from: data))
        func table(_ name: String) -> [Int: Element] {
            Dictionary((root[name]?.children ?? []).compactMap { e in e.attributes["id"].flatMap { Int($0) }.map { ($0, e) } }) { a, _ in a }
        }
        let bars = table("Bars"), voices = table("Voices"), beats = table("Beats"), notes = table("Notes"), rhythms = table("Rhythms")
        var tune = TabTune()
        tune.title = root["Score"]?["Title"]?.text ?? ""
        tune.artist = root["Score"]?["Artist"]?.text ?? ""
        let masters = root["MasterBars"]?.children ?? []
        guard !masters.isEmpty, masters.count <= TabTune.mostBars else { throw masters.isEmpty ? TabFileError.unreadable : .tooLarge }
        for master in masters {
            var bar = TabTune.Bar()
            let time = (master["Time"]?.text ?? "4/4").split(separator: "/").compactMap { Int($0) }
            guard time.count == 2 else { throw TabFileError.unreadable }
            (bar.beats, bar.unit) = (time[0], time[1])
            guard bar.isValid else { throw TabFileError.unreadable }
            if let mark = master["Repeat"] {
                bar.startsRepeat = mark.attributes["start"] == "true"
                if mark.attributes["end"] == "true" { bar.repeats = min(32, max(2, Int(mark.attributes["count"] ?? "2") ?? 2)) }
            }
            bar.endings = Set(master["AlternateEndings"]?.words ?? [])
            if master["Directions"]?["Jump"] != nil { tune.hasJumps = true }
            tune.bars.append(bar)
        }
        for change in root["MasterTrack"]?["Automations"]?.children ?? [] where change["Type"]?.text == "Tempo" {
            let parts = (change["Value"]?.text ?? "").split(separator: " ").compactMap { Double($0) }
            guard let speed = parts.first, speed.isFinite, speed > 0, let bar = change["Bar"]?.words.first else { continue }
            // The second number is the note the tempo counts: 1 eighth, 2 quarter, 3 dotted quarter, 4 half, 5 dotted half.
            let units: [Double: Double] = [1: 0.5, 2: 1, 3: 1.5, 4: 2, 5: 3], unit = units[parts.dropFirst().first ?? 2] ?? 1
            tune.tempos.append(.init(bar: bar, place: min(max(Double(change["Position"]?.text ?? "0") ?? 0, 0), 1), value: TabTune.tempo(speed * unit)))
        }
        func beat(_ id: Int) -> TabTune.Beat? {
            guard let source = beats[id], source["GraceNotes"] == nil,
                  let rhythm = source["Rhythm"]?.attributes["ref"].flatMap({ Int($0) }).flatMap({ rhythms[$0] }) else { return nil }
            var beat = TabTune.Beat()
            beat.value = values[rhythm["NoteValue"]?.text ?? ""] ?? 4
            beat.dots = min(3, Int(rhythm["AugmentationDot"]?.attributes["count"] ?? "0") ?? 0)
            if let t = rhythm["PrimaryTuplet"], let n = Int(t.attributes["num"] ?? ""), let d = Int(t.attributes["den"] ?? ""), 1...64 ~= n, 1...64 ~= d { beat.tuplet = .init(notes: n, inTimeOf: d) }
            beat.words = (source["Lyrics"]?.children ?? []).prefix(5).map { String($0.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)) }
            beat.notes = (source["Notes"]?.words ?? []).prefix(12).compactMap { id in
                guard let note = notes[id], let string = note.property("String")?["String"]?.words.first,
                      let fret = note.property("Fret")?["Fret"]?.words.first, 0...11 ~= string, 0...99 ~= fret else { return nil }
                return .init(string: string, fret: fret, tied: note["Tie"]?.attributes["destination"] == "true", dead: note.property("Muted") != nil)
            }
            return beat
        }
        var column = 0
        for track in root["Tracks"]?.children ?? [] {
            let staves = track["Staves"]?.children ?? []
            defer { column += max(1, staves.count) }
            let tuning = (staves.first?.property("Tuning") ?? track.property("Tuning"))?["Pitches"]?.words ?? []
            let lines = masters.map { master -> [TabTune.Beat] in
                let ids = master["Bars"]?.words ?? []
                guard ids.indices.contains(column), let bar = bars[ids[column]] else { return [] }
                let voice = (bar["Voices"]?.words ?? []).lazy.filter { $0 >= 0 }.compactMap { voices[$0] }.first
                return (voice?["Beats"]?.words ?? []).prefix(TabTune.mostBeats).compactMap(beat)
            }
            var part = TabTune.Track(name: track["Name"]?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", tuning: 1...12 ~= tuning.count ? tuning : [], bars: lines)
            part.isDrums = track["InstrumentSet"]?["Type"]?.text == "drumKit"
            if part.syllables == 0 {
                for (verse, line) in (track["Lyrics"]?.children ?? []).prefix(5).enumerated() {
                    part.sing(line["Text"]?.text ?? "", from: line["Offset"]?.words.first ?? 0, verse: verse)
                }
            }
            tune.tracks.append(part)
        }
        guard tune.tracks.contains(where: \.isPlayable) else { throw TabFileError.noStrings }
        return tune
    }
}
