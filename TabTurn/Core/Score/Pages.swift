import Foundation

extension ScoreSlice {
    var boundsLabel: String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return "\((top * 100).formatted(format))–\((bottom * 100).formatted(format))%"
    }
}

struct MusicPage: Identifiable {
    let lines: ArraySlice<Staff>
    let id: Int
    let slice: ScoreSlice?
    var regions: [ScoreRegion] = []
    var paperHeight: CGFloat = 0
    /// Visit indices on screen. Rows before `id` are retained from the previous screen.
    var visibleStart: Int
    var visibleEnd: Int
    /// Music width relative to the viewport. Fixed pages keep 1 and fit their paper.
    var widthFraction: CGFloat = 1
    var isOversized = false
    /// Space around responsive rows in 976-wide units; nil keeps the fixed rendering.
    var rowGap: CGFloat?
    /// Imported responsive rows, one region list per row.
    var sections: [[ScoreRegion]] = []

    init(lines: ArraySlice<Staff>, entry: Int? = nil) {
        self.lines = lines
        id = entry ?? lines.startIndex
        slice = nil
        visibleStart = lines.startIndex
        visibleEnd = lines.endIndex
    }

    init(slice: ScoreSlice, index: Int) {
        lines = []
        id = index
        self.slice = slice
        visibleStart = index
        visibleEnd = index + 1
    }

    var label: String {
        if let slice {
            let source = slice.sourceLabel
            return slice.top == 0 && slice.bottom == 1 ? source : "\(source) · \(slice.boundsLabel)"
        }
        var phrases: [ClosedRange<Int>] = []
        for line in lines[id...] {
            if let last = phrases.last, last.upperBound + 1 == line.bars.lowerBound {
                phrases[phrases.count - 1] = last.lowerBound...line.bars.upperBound
            } else {
                phrases.append(line.bars)
            }
        }
        let range = phrases.map { "\($0.lowerBound)–\($0.upperBound)" }.joined(separator: " → ")
        return localized("Bars %1$@", range)
    }
}

struct ReadingLayout {
    let pages: [MusicPage]
    let index: Int
    var current: MusicPage { pages[index] }

    init(pages: [MusicPage], position: Int) {
        self.pages = Self.fitted(pages)
        index = min(max(0, position), pages.count - 1)
    }

    init(song: Song, size: CGSize, position: Int, overlap: Int = 0) {
        self.init(song: song, wide: Self.isWide(size), position: position, overlap: overlap)
    }

    init(song: Song, wide: Bool, position: Int, overlap: Int) {
        // Every portrait page splits at a complete system. The line index distinguishes
        // the two passes through 22–29 even when the window changes shape mid-song.
        let ends = switch song {
        case .horizon: wide ? [2, 5, 7, 9, 11, 13, 15, 18, 20, 22] : [5, 9, 13, 18, 22]
        case .start: wide ? [2, 5, 8, 11, 14, 17, 19, 21] : [5, 11, 17, 21]
        }
        let score = song.lines
        pages = Self.fitted(zip([0] + ends, ends).map { start, end in
            MusicPage(lines: score[max(0, start - overlap)..<end], entry: start)
        })
        index = pages.lastIndex { $0.id <= position } ?? 0
    }

    static func isWide(_ size: CGSize) -> Bool { size.width > size.height * 0.9 }

    /// A single height budget at unit width. The last, shorter page cannot zoom in.
    static func fitted(_ pages: [MusicPage]) -> [MusicPage] {
        guard pages.first?.paperHeight == 0 else { return pages }
        let height = pages.map { page -> CGFloat in
            if page.slice != nil { return page.regions.totalHeight }
            return page.lines.reduce(CGFloat(16)) { $0 + $1.y.upperBound - $1.y.lowerBound + 16 } / 976
        }.max() ?? 0
        return pages.map { page in
            var fitted = page
            fitted.paperHeight = height
            return fitted
        }
    }
}
