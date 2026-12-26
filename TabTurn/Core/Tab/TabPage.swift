import CoreGraphics
import Foundation

/// A tab laid out for one width. Its screens share it, and its identity keys their pictures.
final class TabSheet: Sendable {
    let paper: TabPaper
    init(_ paper: TabPaper) { self.paper = paper }
}

/// The rows of one screen.
struct TabPage: Hashable {
    let sheet: TabSheet
    let rows: Range<Int>

    static func == (a: Self, b: Self) -> Bool { a.sheet === b.sheet && a.rows == b.rows }
    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(sheet))
        hasher.combine(rows)
    }

    private var paper: TabPaper { sheet.paper }
    private var top: CGFloat { rows.lowerBound == 0 ? 0 : paper.rows[rows.lowerBound].top }
    var height: CGFloat { paper.rows[rows.upperBound - 1].top + paper.rows[rows.upperBound - 1].height - top }
    var visits: Range<Int> { paper.rows[rows.lowerBound].bars[0].visit..<paper.rows[rows.upperBound - 1].bars.last!.visit + 1 }

    /// From the sheet to a view of this size, when the music takes a part of its width.
    func transform(in size: CGSize, fraction: CGFloat) -> CGAffineTransform {
        let scale = size.width * fraction / paper.width
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: size.width * (1 - fraction) / 2, ty: -top * scale)
    }

    func draw(in context: CGContext, size: CGSize, fraction: CGFloat) {
        context.saveGState()
        context.concatenate(transform(in: size, fraction: fraction))
        paper.draw(rows, title: rows.lowerBound == 0, in: context)
        context.restoreGState()
    }

    /// The lines a bar is printed on, one frame for each bar of the screen.
    func frames(in size: CGSize, fraction: CGFloat) -> [CGRect] {
        let place = transform(in: size, fraction: fraction)
        return paper.rows[rows].flatMap { row in
            let lines = CGRect(x: paper.style.margin, y: row.staff - 6, width: paper.width - 2 * paper.style.margin, height: row.top + row.height - row.staff - 8)
            return row.bars.map { _ in lines.applying(place) }
        }
    }

    /// What sounds at a moment of a bar: its notes, and the syllable sung over them.
    func marks(visit: Int, part: Double) -> [TabPaper.Mark] {
        paper.places.filter { $0.visit == visit && rows.contains($0.row) && $0.from <= part + 1e-9 && part < $0.to - 1e-9 }.flatMap(\.marks)
    }
}

extension ReadingLayout {
    /// Every bar is a visit, so the clock, a loop and a held turn know bars. A screen shows whole rows of them.
    static func tab(_ sheet: TabSheet, bars: [ScoreSlice], size: CGSize, options: LayoutOptions) -> ReadingLayout {
        let paper = sheet.paper, room = size.height * paper.width / max(1, size.width)
        let limit = min(max(options.rowLimit, 0), 6)
        let windows = windows(count: paper.rows.count, limit: limit, overlap: min(max(options.overlap, 0), 2)) {
            TabPage(sheet: sheet, rows: $0).height <= room
        }
        // A row count shares one scale through the last screen, as for a PDF.
        let shared = limit > 0 ? windows.map { room / TabPage(sheet: sheet, rows: $0.start..<$0.end).height }.reduce(1, min) : 1
        let pages = windows.map { window in
            let tab = TabPage(sheet: sheet, rows: window.start..<window.end), entry = paper.rows[window.entry].bars[0].visit
            var page = MusicPage(slice: bars[entry], index: entry)
            page.visibleStart = tab.visits.lowerBound
            page.visibleEnd = tab.visits.upperBound
            page.paperHeight = tab.height / paper.width
            page.widthFraction = min(shared, room / tab.height)
            page.tab = tab
            return page
        }
        return ReadingLayout(pages: pages, position: 0)
    }
}
