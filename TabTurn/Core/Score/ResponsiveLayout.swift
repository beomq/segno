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

        let windows = windows(count: heights.count, limit: limit, overlap: overlap) { height($0) * percent <= room }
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

    /// The rows of each screen: from a retained one, the first new one, and the end.
    static func windows(count: Int, limit: Int, overlap: Int, fits: (Range<Int>) -> Bool) -> [(start: Int, entry: Int, end: Int)] {
        var windows: [(start: Int, entry: Int, end: Int)] = []
        var entry = 0
        while entry < count {
            var start: Int
            var end: Int
            if limit > 0 {
                start = max(0, entry - min(overlap, limit - 1))
                end = min(count, start + limit)
            } else {
                // Keep as many preceding lines as fit at the requested width.
                start = max(0, entry - overlap)
                while start < entry && !fits(start..<entry + 1) { start += 1 }
                end = entry + 1
                while end < count && fits(start..<end + 1) { end += 1 }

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
        return windows
    }
}
