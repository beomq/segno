import Foundation

extension Song {
    /// Printed quarter notes per minute. Personal practice speeds do not change this reference.
    var printedBPM: Int {
        switch self {
        case .horizon: 73
        case .start: 109
        }
    }
}

struct TurnOptions: Equatable {
    var bpm: Int
    var countIn = 4
    var overlap = 1
    var earlyBars = 1

    init(song: Song, defaults: UserDefaults? = nil) {
        bpm = song.printedBPM
        guard let saved = defaults?.dictionary(forKey: "auto.\(song.rawValue)") as? [String: Int] else { return }
        if let tempo = saved["bpm"], (30...240).contains(tempo) { bpm = tempo }
        if let count = saved["count"], [0, 4, 8].contains(count) { countIn = count }
        if let rows = saved["overlap"], (0...2).contains(rows) { overlap = rows }
        if let lead = saved["early"], (0...2).contains(lead) { earlyBars = lead }
    }

    func store(for song: Song, in defaults: UserDefaults?) {
        defaults?.set(["bpm": bpm, "count": countIn, "overlap": overlap, "early": earlyBars],
                      forKey: "auto.\(song.rawValue)")
    }
}

/// The same printed bar can have two different offsets in performance order.
struct BeatMap {
    let song: Song
    let starts: [Int]
    let bars: [Int]
    let downbeats: [Int]
    var end: Int { bars.count }

    init(song: Song) {
        self.song = song
        var starts = [Int]()
        var downbeats = [Int]()
        var bars = [Int]()
        for line in song.lines {
            starts.append(bars.count)
            for bar in line.bars {
                downbeats.append(bars.count)
                let beats = song == .horizon && bar == 55 ? 5 : 4
                bars.append(contentsOf: repeatElement(bar, count: beats))
            }
        }
        self.starts = starts
        self.bars = bars
        self.downbeats = downbeats
    }

    func line(at beat: Int) -> Int { starts.lastIndex { $0 <= beat } ?? 0 }
}

struct TurnPlan {
    let pages: [MusicPage]
    private let entries: [Int]
    private let turns: [Int]

    init(map: BeatMap, size: CGSize, options: TurnOptions) {
        let plain = ReadingLayout(song: map.song, size: size, position: 0).pages
        if options.overlap == 0 {
            pages = plain
        } else {
            // Refill the space below the retained lines instead of shrinking a full
            // extra page into the same window. Heights are in the PDF's 1000-wide units.
            let score = map.song.lines
            let budget = plain.map { page in
                page.lines.reduce(CGFloat.zero) { $0 + $1.y.upperBound - $1.y.lowerBound + 16 }
            }.max() ?? 0
            var windows = [MusicPage]()
            var start = 0
            while start < score.count {
                var height: CGFloat = 0
                var end = start
                while end < score.count {
                    let line = score[end]
                    height += line.y.upperBound - line.y.lowerBound + 16
                    if height > budget && end - start > options.overlap { break }
                    end += 1
                }
                windows.append(MusicPage(lines: score[start..<end]))
                if end == score.count { break }
                start = end - options.overlap
            }
            pages = windows
        }

        // The preview changes what is visible, never the duration of a line.
        var entries = [0]
        var turns = [0]
        for page in pages.dropLast() {
            let boundary = map.starts[page.lines.endIndex]
            entries.append(boundary)
            let bar = map.downbeats.firstIndex(of: boundary) ?? 0
            let lead = options.overlap == 0 ? 0 : options.earlyBars
            turns.append(map.downbeats[max(0, bar - lead)])
        }
        self.entries = entries
        self.turns = turns
    }

    /// Responsive screens decide their own retained lines, so `options.overlap` is unused.
    /// An early turn never comes before the first retained line, or the previous screen's
    /// first new line, has started. Retained lines of rests need no reading, so the turn
    /// comes as soon as the first of them begins.
    init(map: BeatMap, pages: [MusicPage], options: TurnOptions) {
        self.pages = pages
        let lines = map.song.lines
        var entries = [0]
        var turns = [0]
        for page in pages.dropFirst() {
            let boundary = map.starts[page.id]
            let bar = map.downbeats.firstIndex(of: boundary) ?? 0
            let lead = page.visibleStart < page.id ? options.earlyBars : 0
            var quiet = page.id
            while quiet > page.visibleStart, lines[quiet - 1].rests { quiet -= 1 }
            let earliest = max(map.starts[page.visibleStart], entries[entries.count - 1])
            turns.append(max(min(map.downbeats[max(0, bar - lead)], map.starts[quiet]), earliest))
            entries.append(boundary)
        }
        self.entries = entries
        self.turns = turns
    }

    func entryBeat(_ index: Int) -> Int { entries[index] }

    func layout(at beat: Int) -> ReadingLayout {
        ReadingLayout(pages: pages, position: turns.lastIndex { $0 <= beat } ?? 0)
    }
}
