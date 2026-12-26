import CoreGraphics
import Foundation

/// The first page of a tab for the shelf. The reader draws every row anew for its own width.
enum TabCover {
    private static let page = CGSize(width: 595, height: 842)

    static func pdf(_ tune: TabTune, part: TabPart) throws -> Data {
        let paper = TabPaper(tune, track: part.track, words: part.words, width: 760), scale = page.width / paper.width
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw TabFileError.unreadable }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: page.height)
        context.scaleBy(x: scale, y: -scale)
        let shown = paper.rows.prefix { $0.top + $0.height <= page.height / scale }.count
        paper.draw(0..<max(1, shown), title: true, in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// One place for every bar in playing order. The clock, a loop and a held turn count these.
    static func bars(of tune: TabTune, track: Int) -> [ScoreSlice] {
        tune.visits.map { visit in
            var bar = ScoreSlice(page: 1)
            bar.rests = tune.tracks[track].bars[visit.bar].allSatisfy(\.isRest)
            bar.estimatedMeasures = 1
            return bar
        }
    }
}
