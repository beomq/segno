import Foundation

/// The app's own score: what was read from a file, and what could be written to one.
struct TabTune: Codable, Equatable, Sendable {
    struct Note: Codable, Equatable, Sendable { let string: Int, fret: Int, tied: Bool, dead: Bool }
    struct Tuplet: Codable, Equatable, Sendable { var notes = 1, inTimeOf = 1 }
    struct Beat: Codable, Equatable, Sendable {
        var value = 4, dots = 0, tuplet = Tuplet(), notes: [Note] = []
        /// What is sung on this beat, one entry for each verse.
        var words: [String] = []
        var isRest: Bool { notes.isEmpty }
        /// Length in quarter notes.
        var length: Double {
            let plain = 4 / Double(value) * (2 - pow(0.5, Double(dots)))
            return plain * Double(tuplet.inTimeOf) / Double(tuplet.notes)
        }
    }
    struct Bar: Codable, Equatable, Sendable {
        var beats = 4, unit = 4, startsRepeat = false, repeats = 0, endings: Set<Int> = []
        var length: Double { Double(beats) * 4 / Double(unit) }
        var isValid: Bool { 1...64 ~= beats && [1, 2, 4, 8, 16, 32, 64].contains(unit) }
    }
    struct Track: Codable, Equatable, Sendable {
        let name: String, tuning: [Int]
        var bars: [[Beat]]
        var isDrums = false
        var syllables: Int { bars.reduce(0) { $0 + $1.count { !$0.words.allSatisfy(\.isEmpty) } } }
        /// A singer's track is often written on one placeholder pitch. It lends its words and is never drawn.
        var isPlayable: Bool {
            guard !isDrums, 3...12 ~= tuning.count, tuning.contains(where: { $0 > 0 }) else { return false }
            var pitches = Set<Int>()
            for beat in bars.joined() { for note in beat.notes where !note.tied { pitches.insert(tuning[min(note.string, tuning.count - 1)] + note.fret) } }
            return pitches.count > 1 || syllables == 0
        }

        /// Words written as one text for the track go to the played beats in turn. A hyphen divides
        /// a word, a plus joins two on one beat, and brackets hold remarks.
        mutating func sing(_ text: String, from first: Int, verse: Int) {
            var syllables: [String] = [], word = "", isRemark = false
            func end() { if !word.isEmpty { syllables.append(TabTune.text(word, 64)); word = "" } }
            for character in text {
                switch character {
                case "[": isRemark = true
                case "]": isRemark = false
                case _ where isRemark: break
                case "-": word.append("-"); end()
                case "+": word.append(" ")
                case _ where character.isWhitespace: end()
                default: word.append(character)
                }
            }
            end()
            var next = syllables.startIndex
            for b in bars.indices.dropFirst(max(0, first)) {
                for i in bars[b].indices where next < syllables.endIndex && bars[b][i].notes.contains(where: { !$0.tied }) {
                    while bars[b][i].words.count <= verse { bars[b][i].words.append("") }
                    bars[b][i].words[verse] = syllables[next]
                    next += 1
                }
            }
        }

        /// The older files leave out the fret of a tied note.
        mutating func resolveTies() {
            var frets = [Int](repeating: 0, count: 16)
            for b in bars.indices {
                for i in bars[b].indices {
                    for n in bars[b][i].notes.indices {
                        let note = bars[b][i].notes[n]
                        if note.tied { bars[b][i].notes[n] = .init(string: note.string, fret: frets[note.string], tied: true, dead: note.dead) }
                        else { frets[note.string] = note.fret }
                    }
                }
            }
        }
    }
    func partName(_ track: Int) -> String { tracks[track].name.isEmpty ? localized("Part %1$@", track + 1) : tracks[track].name }

    /// The first track one can play, and the track whose words belong over it: its own, or the one that sings most.
    var firstPlayable: Int? { tracks.firstIndex(where: \.isPlayable) }
    func singer(for track: Int) -> Int? {
        if tracks[track].syllables > 0 { return track }
        return tracks.indices.filter { tracks[$0].syllables > 0 }.max { tracks[$0].syllables < tracks[$1].syllables }
    }
    static let mostBars = 4096, mostBeats = 256, mostTracks = 256, usualTempo = 120.0
    static func tempo(_ value: Double) -> Double { min(max(value, 10), 600) }
    /// A name or a syllable from a file. Nobody wrote one that is longer.
    static func text(_ value: String, _ most: Int = 200) -> String { String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(most)) }
    static func tuning(_ pitches: [Int]) throws -> [Int] {
        guard pitches.allSatisfy({ 0...127 ~= $0 }) else { throw TabFileError.unreadable }
        return pitches
    }

    /// Counts the beats and notes of all tracks while they are read. Bars are named by number in a file,
    /// so that a small one can ask for the same full bar again and again.
    struct Budget {
        /// The largest file at hand has 19,000. This many take about 250 MB until they are stored.
        static let most = 400_000
        private var left = most
        mutating func take(_ beats: [Beat]) throws {
            left -= beats.reduce(beats.count) { $0 + $1.notes.count }
            guard left >= 0 else { throw TabFileError.tooLarge }
        }
    }

    var title = "", artist = "", bars: [Bar] = [], tracks: [Track] = []
    /// Quarter notes a minute, from a bar and a place in it (0..<1).
    struct Tempo: Codable, Equatable, Sendable { let bar: Int, place: Double; var value: Double }
    var tempos: [Tempo] = []
    /// The file asks for a D.C., a D.S. or a coda. It is played as written, and the reader says so.
    var hasJumps = false

    struct Visit: Equatable { let bar: Int, pass: Int }

    /// Bars in playing order. A broken repeat plays straight on.
    var visits: [Visit] {
        var played: [Visit] = [], start = 0, pass = 1, bar = 0, turned = -1
        while bar < bars.count, played.count < 4096 {
            let info = bars[bar]
            if info.startsRepeat, start != bar { start = bar; pass = 1 }
            if info.endings.isEmpty || info.endings.contains(pass) {
                // Past the last sign that sent us back, the music is played for the first time again.
                played.append(.init(bar: bar, pass: bar > turned && info.endings.isEmpty ? 1 : pass))
            }
            if info.repeats > 1, info.endings.isEmpty || info.endings.contains(pass) {
                if pass < info.repeats { pass += 1; turned = max(turned, bar); bar = start; continue }
                start = bar + 1
                pass = 1
            }
            bar += 1
        }
        // Endings that no pass ever reaches leave nothing. Then the bars are played as they stand.
        return played.isEmpty ? bars.indices.map { .init(bar: $0, pass: 1) } : played
    }
}

/// Which part of a tab is played, and whose words stand over it.
struct TabPart: Codable, Hashable, Sendable {
    var track: Int
    var words: Int?
}

/// The file's own beats as seconds: one start for every bar in playing order, and the end.
struct TabClock: Equatable {
    private(set) var starts: [Double] = [0]
    /// Only bars in which the tempo changes: (share of the time, share of the beats).
    private var bends: [Int: [SIMD2<Double>]] = [:]
    var end: Double { starts[starts.count - 1] }

    init(_ tune: TabTune) {
        let changes = Dictionary(grouping: tune.tempos, by: \.bar).mapValues { $0.sorted { $0.place < $1.place } }
        var tempo = changes[0]?.first?.value ?? TabTune.usualTempo
        for (index, visit) in tune.visits.enumerated() {
            var from = 0.0, seconds = 0.0, knots = [SIMD2(0.0, 0.0)]
            let length = tune.bars[visit.bar].length
            for change in changes[visit.bar] ?? [] {
                seconds += (change.place - from) * length * 60 / tempo
                if change.place > from { knots.append(SIMD2(seconds, change.place)) }
                (from, tempo) = (change.place, change.value)
            }
            seconds += (1 - from) * length * 60 / tempo
            if knots.count > 1 { bends[index] = knots.map { SIMD2($0.x / seconds, $0.y) } + [SIMD2(1, 1)] }
            starts.append(end + seconds)
        }
    }

    /// The same bars on a recording, given the seconds at which some of them were heard to begin.
    /// Between two marks the beats stretch evenly. Beyond them the tempo of the file goes on, or the pace
    /// the marks show once they lie far enough apart for a late tap not to matter.
    func fitted(to marks: [Int: Double]) -> TabClock? {
        let marks = marks.filter { $0.key >= 0 && $0.key < starts.count - 1 }.sorted { $0.key < $1.key }
        guard let first = marks.first, let last = marks.last else { return nil }
        let span = starts[last.key] - starts[first.key], pace = span >= Self.telling ? (last.value - first.value) / span : 1
        var result = self, next = 0
        for index in starts.indices {
            while next < marks.count, marks[next].key <= index { next += 1 }
            if next == 0 || next == marks.count {
                let near = next == 0 ? first : last
                result.starts[index] = near.value + (starts[index] - starts[near.key]) * pace
            } else {
                let a = marks[next - 1], b = marks[next]
                result.starts[index] = a.value + (starts[index] - starts[a.key]) / (starts[b.key] - starts[a.key]) * (b.value - a.value)
            }
        }
        return result
    }
    private static let telling = 30.0

    /// The bar that sounds at a moment, and how much of its beats has passed (0..<1).
    func place(at seconds: Double) -> (visit: Int, part: Double) {
        var low = 0, high = starts.count - 1
        while low + 1 < high {
            let middle = (low + high) / 2
            if starts[middle] <= seconds { low = middle } else { high = middle }
        }
        let time = min(max((seconds - starts[low]) / (starts[low + 1] - starts[low]), 0), 1.0.nextDown)
        guard let bend = bends[low], let next = bend.firstIndex(where: { $0.x > time }), next > 0 else { return (low, time) }
        let a = bend[next - 1], b = bend[next]
        return (low, min(a.y + (b.y - a.y) * (time - a.x) / (b.x - a.x), 1.0.nextDown))
    }
}
