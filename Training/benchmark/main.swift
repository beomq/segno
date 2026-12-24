import CoreGraphics
import Foundation

// The system pass locates individual recognition errors. The row pass follows
// the actual suggested cuts, including cases where a card contains two systems.
func symbol(_ sign: RowSigns.Sign) -> String {
    switch sign {
    case .bar: "|"
    case .start: "S"
    case .end: "E"
    case .both: "B"
    case .ending: "V"
    }
}

enum ScanError: Error { case unreadable, missingPage, missingRow }

func scan(_ url: URL) throws -> String {
    guard let doc = CGPDFDocument(url as CFURL), doc.numberOfPages > 0 else { throw ScanError.unreadable }
    let pages = try (1...doc.numberOfPages).map {
        guard let page = doc.page(at: $0) else { throw ScanError.missingPage }
        return page
    }
    let slices = pages.map { ScoreSlice(page: $0.pageNumber) }
    let paper = pages.map { PageGeometry($0) }
    #if SYSTEM_BREAKS
    let (rows, signs) = try ScoreScan.analyze(slices, paper: paper, in: doc, source: url)
    #else
    let rows = PDFLayout.suggestedRows(slices, paper: paper)
    #if LEGACY_REPEAT_SCAN
    let signs = try ScoreScan.read(rows, in: doc)
    #else
    let signs = try ScoreScan.read(rows, in: doc, source: url)
    #endif
    #endif
    var systems: [String] = []
    var owners: [Int] = []
    var reader: SignReader?
    for page in pages {
        guard let scan = PageScan(page) else { throw ScanError.unreadable }
        let height = Double(scan.height)
        let groups = scan.systems
        for (index, group) in groups.enumerated() {
            guard let first = group.first, let last = group.last else { throw ScanError.missingRow }
            let above = index > 0 ? groups[index - 1].last : nil
            let below = index + 1 < groups.count ? groups[index + 1].first : nil
            let top = above.map { Double($0.bottom + first.top) / (2 * height) } ?? 0
            let bottom = below.map { Double(last.bottom + $0.top) / (2 * height) } ?? 1
            let middle = Double(first.top + first.bottom) / (2 * height)
            let reading = try scan.row(top: top, bottom: bottom, reader: &reader)
            systems.append(reading.signs.map(symbol).joined())
            guard let owner = rows.firstIndex(where: {
                $0.page == page.pageNumber && $0.top <= middle && middle < $0.bottom
            }) else { throw ScanError.missingRow }
            owners.append(owner)
        }
    }
    let order = RepeatOrder.rows(signs).flatMap { row in
        owners.indices.filter { owners[$0] == row }.map { String($0 + 1) }
    }
    return [url.deletingPathExtension().lastPathComponent, String(pages.count), String(rows.count),
            String(systems.count), systems.joined(separator: ","),
            signs.map { $0.signs.map(symbol).joined() }.joined(separator: ","),
            order.joined(separator: ","), owners.map(String.init).joined(separator: ",")].joined(separator: "\t")
}

for path in CommandLine.arguments.dropFirst() {
    do {
        print(try scan(URL(fileURLWithPath: path)))
    } catch {
        FileHandle.standardError.write(Data("Could not read \(URL(fileURLWithPath: path).lastPathComponent)\n".utf8))
        exit(1)
    }
}
