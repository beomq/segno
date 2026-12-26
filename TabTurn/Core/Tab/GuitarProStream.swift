import Foundation

/// Guitar Pro 5.0 and 5.1, a stream without lengths to skip by. Every field has to be read in order,
/// and every count in it may be a lie: reading past the end or an impossible value ends the import.
struct GuitarProStream {
    private let bytes: [UInt8]
    private var at = 0
    private var old = false

    static func read(_ data: Data) throws -> TabTune {
        var stream = GuitarProStream(data)
        return try stream.tune()
    }

    private init(_ data: Data) { bytes = [UInt8](data) }

    private mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= bytes.count - at else { throw TabFileError.unreadable }
        at += count
    }
    private mutating func byte() throws -> Int { try skip(1); return Int(bytes[at - 1]) }
    private mutating func signed() throws -> Int { Int(Int8(truncatingIfNeeded: try byte())) }
    private mutating func short() throws -> Int { try skip(2); return Int(bytes[at - 2]) | Int(bytes[at - 1]) << 8 }
    private mutating func int() throws -> Int {
        try skip(4)
        return Int(Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[at - 4 + $1]) << (8 * UInt32($1)) }))
    }
    private mutating func count(upTo limit: Int) throws -> Int {
        let value = try int()
        guard value >= 0 else { throw TabFileError.unreadable }
        guard value <= limit else { throw TabFileError.tooLarge }
        return value
    }
    /// A field of fixed size that says in its first byte how much of it is text.
    private mutating func text(field: Int) throws -> String {
        let length = try byte()
        try skip(field)
        return Self.decode(bytes[(at - field)..<(at - field + min(length, field))])
    }
    /// The outer size counts the inner length byte too.
    private mutating func text() throws -> String {
        let size = try int()
        guard size >= 1 else { _ = try byte(); return "" }
        return try text(field: size - 1)
    }
    private static func decode(_ bytes: ArraySlice<UInt8>) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .windowsCP1252) ?? String(decoding: bytes, as: UTF8.self)
    }

    private mutating func tune() throws -> TabTune {
        let version = try text(field: 30)
        guard version.hasPrefix("FICHIER GUITAR PRO v5.") else { throw TabFileError.unreadable }
        old = version.hasSuffix("v5.00")
        var tune = TabTune()
        tune.title = TabTune.text(try text())
        _ = try text()
        tune.artist = TabTune.text(try text())
        for _ in 0..<6 { _ = try text() }
        for _ in 0..<(try count(upTo: 4096)) { _ = try text() }
        let singer = try int() - 1
        let verses = try (0..<5).map { _ -> (bar: Int, text: String) in
            let bar = try int(), size = try count(upTo: 1 << 20)
            try skip(size)
            return (bar - 1, Self.decode(bytes[(at - size)..<at]))
        }
        if !old { try skip(8 + 11) }
        try skip(7 * 4 + 2)
        for _ in 0..<10 { _ = try text() }
        _ = try text()
        let tempo = try int()
        if !old { try skip(1) }
        try skip(1 + 4 + 64 * 12)
        // Five places to go to, then fourteen orders to go there.
        let directions = try (0..<19).map { _ in try short() }
        tune.hasJumps = directions.dropFirst(5).contains { $0 != 0xFFFF }
        try skip(4)
        let bars = try count(upTo: TabTune.mostBars), tracks = try count(upTo: TabTune.mostTracks)
        guard bars > 0, tracks > 0 else { throw TabFileError.unreadable }
        tune.tempos = [.init(bar: 0, place: 0, value: TabTune.tempo(Double(tempo)))]
        for index in 0..<bars { tune.bars.append(try bar(after: tune.bars.last, first: index == 0)) }
        for index in 0..<tracks {
            tune.tracks.append(try track(first: index == 0))
        }
        try skip(old ? 2 : 1)
        var budget = TabTune.Budget()
        for bar in 0..<bars {
            // Several tracks may write the same change of tempo.
            var changed = Set<Int>()
            for index in 0..<tracks {
                var place = 0.0, changes: [(Double, Double)] = []
                let first = try voice(strings: tune.tracks[index].tuning.count, changes: &changes, place: &place)
                place = 0
                let second = try voice(strings: tune.tracks[index].tuning.count, changes: &changes, place: &place)
                let line = first.contains { !$0.isRest } || second.allSatisfy(\.isRest) ? first : second
                try budget.take(line)
                tune.tracks[index].bars.append(line)
                let length = tune.bars[bar].length
                for (at, value) in changes {
                    if bar == 0, at == 0 { tune.tempos[0].value = value }
                    else if changed.insert(Int((min(at / length, 1) * 1e6).rounded())).inserted { tune.tempos.append(.init(bar: bar, place: min(at / length, 1), value: value)) }
                }
                // The last bar of a file from another program may lack its line break byte.
                if at < bytes.count { try skip(1) }
            }
        }
        for index in tune.tracks.indices { tune.tracks[index].resolveTies() }
        if tune.tracks.indices.contains(singer) {
            for (verse, line) in verses.enumerated() { tune.tracks[singer].sing(line.text, from: line.bar, verse: verse) }
        }
        guard tune.tracks.contains(where: \.isPlayable) else { throw TabFileError.noStrings }
        return tune
    }

    private mutating func bar(after last: TabTune.Bar?, first: Bool) throws -> TabTune.Bar {
        if !first { try skip(1) }
        let flags = try byte()
        var bar = TabTune.Bar()
        bar.beats = flags & 1 != 0 ? try signed() : last?.beats ?? 4
        bar.unit = flags & 2 != 0 ? try signed() : last?.unit ?? 4
        guard bar.isValid else { throw TabFileError.unreadable }
        bar.startsRepeat = flags & 4 != 0
        if flags & 8 != 0 { bar.repeats = min(32, max(2, try signed())) }
        if flags & 0x20 != 0 { _ = try text(); try skip(4) }
        if flags & 0x40 != 0 { try skip(2) }
        if flags & 0x10 != 0 { let mask = try byte(); bar.endings = Set((1...8).filter { mask & 1 << ($0 - 1) != 0 }) }
        if flags & 3 != 0 { try skip(4) }
        if flags & 0x10 == 0 { try skip(1) }
        try skip(1)
        return bar
    }

    private mutating func track(first: Bool) throws -> TabTune.Track {
        if first || old { try skip(1) }
        let flags = try byte(), name = try text(field: 40), strings = try count(upTo: 7)
        let tuning = try (0..<7).map { _ in try int() }
        try skip(4)
        let channel = try int()
        try skip(4 + 4 + 4 + 4 + 2 + 3 + 12 + 12)
        try instrument()
        if !old { try skip(4); _ = try text(); _ = try text() }
        // The file counts strings from the highest. This app counts from the lowest, as newer files do.
        var track = TabTune.Track(name: TabTune.text(name), tuning: try TabTune.tuning(tuning.prefix(strings).reversed()), bars: [])
        track.isDrums = flags & 1 != 0 || channel == 10
        return track
    }

    private mutating func instrument() throws { try skip(12 + (old ? 3 : 4)) }

    private mutating func voice(strings: Int, changes: inout [(Double, Double)], place: inout Double) throws -> [TabTune.Beat] {
        var beats: [TabTune.Beat] = []
        for _ in 0..<(try count(upTo: TabTune.mostBeats)) {
            let (beat, isEmpty, tempo) = try beat(strings: strings)
            if let tempo { changes.append((place, tempo)) }
            guard !isEmpty else { continue }
            place += beat.length
            beats.append(beat)
        }
        return beats
    }

    private mutating func beat(strings: Int) throws -> (TabTune.Beat, isEmpty: Bool, tempo: Double?) {
        let flags = try byte(), status = flags & 0x40 != 0 ? try byte() : 1
        var beat = TabTune.Beat(), tempo: Double?
        let value = try signed()
        guard -2...5 ~= value else { throw TabFileError.unreadable }
        beat.value = 1 << (value + 2)
        beat.dots = flags & 1
        if flags & 0x20 != 0 {
            let n = try int()
            if let time = [3: 2, 5: 4, 6: 4, 7: 4, 9: 8, 10: 8, 11: 8, 12: 8, 13: 8][n] { beat.tuplet = .init(notes: n, inTimeOf: time) }
        }
        if flags & 2 != 0 { try chord() }
        if flags & 4 != 0 { _ = try text() }
        if flags & 8 != 0 {
            let one = try byte(), two = try byte()
            if one & 0x20 != 0 { try skip(1) }
            if two & 4 != 0 { try bend() }
            if one & 0x40 != 0 { try skip(2) }
            if two & 2 != 0 { try skip(1) }
        }
        if flags & 0x10 != 0 { tempo = try mix() }
        let played = try byte()
        for string in 0..<7 where played & 0x40 >> string != 0 {
            let note = try self.note(string: strings - 1 - string)
            if string < strings { beat.notes.append(note) }
        }
        beat.notes.reverse()
        if try short() & 0x800 != 0 { try skip(1) }
        if status == 2 { beat.notes = [] }
        return (beat, status == 0, tempo)
    }

    private mutating func note(string: Int) throws -> TabTune.Note {
        let flags = try byte(), kind = flags & 0x20 != 0 ? try byte() : 1
        if flags & 0x10 != 0 { try skip(1) }
        let fret = flags & 0x20 != 0 ? try signed() : 0
        if flags & 0x80 != 0 { try skip(2) }
        if flags & 1 != 0 { try skip(8) }
        try skip(1)
        if flags & 8 != 0 {
            let one = try byte(), two = try byte()
            if one & 1 != 0 { try bend() }
            if one & 0x10 != 0 { try skip(5) }
            if two & 4 != 0 { try skip(1) }
            if two & 8 != 0 { try skip(1) }
            if two & 0x10 != 0 { let harmonic = try byte(); try skip(harmonic == 2 ? 3 : harmonic == 3 ? 1 : 0) }
            if two & 0x20 != 0 { try skip(2) }
        }
        return .init(string: string, fret: min(99, max(0, fret)), tied: kind == 2, dead: kind == 3)
    }

    private mutating func bend() throws {
        try skip(5)
        try skip(9 * (try count(upTo: 256)))
    }

    private mutating func chord() throws {
        if try byte() != 0 { try skip(106) }
        else { _ = try text(); if try int() != 0 { try skip(24) } }
    }

    /// A change of the mixer. Only its tempo matters here.
    private mutating func mix() throws -> Double? {
        try skip(1)
        try instrument()
        if old { try skip(1) }
        let values = try (0..<6).map { _ in try signed() }
        _ = try text()
        let tempo = try int()
        try skip(values.count { $0 >= 0 })
        if tempo >= 0 { try skip(old ? 1 : 2) }
        try skip(2)
        if !old { _ = try text(); _ = try text() }
        return tempo > 0 ? TabTune.tempo(Double(tempo)) : nil
    }
}
