import CoreGraphics
import Foundation

/// Reader choices per score: music width in percent of the viewport (40...100), rows per
/// screen including retained ones (0 = as many as fit, else 1...6), retained rows (0...2)
/// and row spacing (8, 16 or 24 in the 976-wide units the staff rows use).
struct LayoutOptions: Codable, Equatable {
    var percent: Int = 100
    var rowLimit: Int = 0
    var overlap: Int = 1
    var gap: Int = 16
}

extension MusicPage {
    /// Paper height that shows this page at its width fraction of `width`, gaps included.
    func canvasHeight(for width: CGFloat) -> CGFloat {
        let height = paperHeight > 0 ? paperHeight : ReadingLayout.fitted([self])[0].paperHeight
        return width * widthFraction * height
    }
}

extension ReadingLayout {
    /// One screen per run of rows in performance order. Every screen adds at least one new
    /// row, and `id` is that first new visit. A song uses its own lines and ignores `rows`;
    /// otherwise `rows` are `PDFLayout.pages(overlap: false)`, one row each.
    static func responsive(song: Song?, rows: [MusicPage], size: CGSize,
                           options: LayoutOptions, position: Int, fitTallRows: Bool = false) -> ReadingLayout {
        let percent = CGFloat(min(max(options.percent, 40), 100)) / 100
        let limit = min(max(options.rowLimit, 0), 6)
        let overlap = min(max(options.overlap, 0), 2)
        let gap = CGFloat([8, 16, 24].contains(options.gap) ? options.gap : 16)
        let score = song?.lines ?? []
        // Heights per unit of music width, as in `fitted`.
        let heights = song == nil
            ? rows.map { CGFloat($0.regions.totalHeight) }
            : score.map { ($0.y.upperBound - $0.y.lowerBound) / 976 }
        func height(_ range: Range<Int>) -> CGFloat {
            heights[range].reduce(gap / 976 * CGFloat(range.count + 1), +)
        }
        let room = size.width > 0 ? size.height / size.width : 0

        var windows: [(start: Int, entry: Int, end: Int)] = []
        var entry = 0
        while entry < heights.count {
            var start: Int
            var end: Int
            if limit > 0 {
                start = max(0, entry - min(overlap, limit - 1))
                end = min(heights.count, start + limit)
            } else {
                // Keep as many preceding lines as fit at the requested width.
                start = max(0, entry - overlap)
                while start < entry && height(start..<entry + 1) * percent > room { start += 1 }
                end = entry + 1
                while end < heights.count && height(start..<end + 1) * percent <= room { end += 1 }

                // If only new lines fit, trade the last slot for the previous line.
                // A single slot always belongs to the new line.
                if overlap > 0, entry > 0, start == entry, end > entry + 1 {
                    start -= 1
                    end -= 1
                }
            }
            windows.append((start, entry, end))
            entry = end
        }
        // A row count shares one scale, set by the tallest screen, through the last one.
        let fraction = limit > 0
            ? windows.map { room / height($0.start..<$0.end) }.reduce(percent, min)
            : percent

        let pages = windows.map { window in
            var page: MusicPage
            if song != nil {
                page = MusicPage(lines: score[window.start..<window.end], entry: window.entry)
            } else {
                page = rows[window.entry]
                page.regions = []
                page.sections = rows[window.start..<window.end].map(\.regions)
                page.visibleStart = window.start
                page.visibleEnd = window.end
            }
            page.paperHeight = height(window.start..<window.end)
            let oversized = limit == 0 && page.paperHeight * percent > room
            let shrink = oversized && room > 0 && (fitTallRows || window.start < window.entry)
            page.widthFraction = shrink ? min(fraction, room / page.paperHeight) : fraction
            page.isOversized = oversized && !shrink
            page.rowGap = gap
            return page
        }
        return ReadingLayout(pages: pages, position: pages.lastIndex { $0.id <= position } ?? 0)
    }

    /// Flowing paper: every visit is a screen of its own, so a turn, a hold and the clock all move
    /// by one row. No row takes more than half the height, which keeps the next one in sight.
    static func flowing(song: Song?, rows: [MusicPage], size: CGSize, options: LayoutOptions) -> ReadingLayout {
        var single = options
        single.rowLimit = 1
        single.overlap = 0
        let percent = CGFloat(min(max(options.percent, 40), 100)) / 100
        let half = size.width > 0 ? size.height / 2 / size.width : 0
        let pages = responsive(song: song, rows: rows, size: size, options: single, position: 0).pages.map { page in
            var page = page
            page.widthFraction = half > 0 ? min(percent, half / page.paperHeight) : percent
            return page
        }
        return ReadingLayout(pages: pages, position: 0)
    }
}

/// The rows of a flowing score on one long sheet. Neighbours share one gap, as on a turned page.
struct FlowPaper: Equatable {
    private(set) var frames: [CGRect] = []
    /// Distance from the top of the window to the top of the row being played: a third of the
    /// height, or lower when a tall row would lose its top before its time is over.
    private(set) var readingLine: CGFloat = 0

    init() {}

    init(pages: [MusicPage], size: CGSize, scale: CGFloat) {
        func pixels(_ value: CGFloat) -> CGFloat { (value * max(1, scale)).rounded() / max(1, scale) }
        var top: CGFloat = 0
        frames = pages.map { page in
            let frame = CGRect(x: 0, y: top, width: size.width, height: pixels(page.canvasHeight(for: size.width)))
            // Even a sliver of a row lies below the one before it, or there would be no way to flow.
            top = max(frame.minY + 1 / max(1, scale), frame.maxY - pixels((page.rowGap ?? 0) / 976 * size.width * page.widthFraction))
            return frame
        }
        let tallest = frames.map(\.height).max() ?? 0
        readingLine = pixels(min(max(size.height / 3, tallest), size.height / 2))
    }

    /// Indices of the rows that touch a stretch of the sheet.
    func rows(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        func first(_ reached: (CGRect) -> Bool) -> Int {
            var low = 0, high = frames.count
            while low < high {
                let middle = (low + high) / 2
                if reached(frames[middle]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let start = first { $0.maxY > top }
        return start..<max(start, first { $0.minY >= bottom })
    }
}
