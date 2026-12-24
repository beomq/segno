import CoreGraphics
import Foundation
import PDFKit

/// The supported numeric meters all use the quarter note as their beat unit.
struct PrintedTempo: Codable, Hashable, Sendable {
    let bpm: Int
    let beatsPerMeasure: Int

    var isValid: Bool { (30...240).contains(bpm) && (2...4).contains(beatsPerMeasure) }
    var secondsPerMeasure: Double { 60 * Double(beatsPerMeasure) / Double(bpm) }
}

/// A clear meter can constrain recorded beats even when no speed is printed.
/// A conflicting or unsupported meter must not silently become guessed 4/4.
enum ScoreMeter: Codable, Hashable, Sendable {
    case quarter(Int)
    case unsupported

    var beats: Int? {
        if case .quarter(let n) = self, (2...4).contains(n) { return n }
        return nil
    }
}

/// Match a textual direction to a single printed system. A PDF without a
/// usable text layer still gets the regular image-based repeat scan.
struct PrintedDirections {
    private enum Kind { case fine, daCapo, daCapoAlFine, segno, toCoda, dalSegno, coda }
    private struct Mark {
        let kind: Kind
        let page: Int
        let staffMiddle: Double
        let x: CGFloat
        let legacy: Bool
    }

    private let text: PDFDocument?
    private var marks: [Mark] = []
    private var systems: [(page: Int, middle: Double)] = []
    private var ambiguous = false
    private var pagesRead = 0
    private var openingTempo: PrintedTempo?
    private var observedMeter: ScoreMeter?

    var meter: ScoreMeter? {
        guard !ambiguous, pagesRead == text?.pageCount else { return nil }
        return observedMeter
    }

    var tempo: PrintedTempo? {
        guard !ambiguous, pagesRead == text?.pageCount else { return nil }
        return openingTempo
    }

    init(source: URL?) {
        text = source.flatMap { PDFDocument(url: $0) }
    }

    // Match the whole direction, including "al Fine", before looking for a
    // standalone Fine. Some PDF producers put a dynamic on the same line.
    private static let token = try! NSRegularExpression(
        pattern: #"(?i)\b(?:D\.\h*[CS]\.|Da\h+Capo\b|Fine\b|Fin\.|Coda\b|Segno\b)|[𝄋𝄌\uE047\uE048\uF0DE]|(?m:^\h*%\h*$)"#)
    private static let line = try! NSRegularExpression(
        pattern: #"(?i)^\h*(?:(?:p{1,3}|f{1,3}|m[fp]|dim\.|rit\.|rall\.)\h+)?(?:(D\.\h*C\.|Da\h+Capo)(?:\h+(al\h+Fine\.?))?|(Fine\.?|Fin\.))\h*$"#)

    // PDFKit often puts the chord symbols and the instruction in one text line.
    // PDFKit can insert spaces at font changes ("Fm/Ab" or "F m/Ab").
    // Only allow chords before a complete direction, never arbitrary prose.
    private static let chord = #"[A-G][#b♭♯]?(?:\h*(?:maj|dim|aug|sus|add|m))?(?:\h*\d{1,2})?(?:\h*/\h*[A-G][#b♭♯]?)?"#
    private static let navigation = try! NSRegularExpression(
        pattern: #"(?i)^\h*(?:\#(chord)\h+)*(?:(Segno|[𝄋\uE047%])|(To\h+Coda\.?)|((?:D\.\h*S\.|Dal\h+Segno)\h+al\h+Coda\.?)(?:\h+(Coda|[𝄌\uE048\uF0DE]))?|(Coda|[𝄌\uE048\uF0DE]))\h*$"#)
    private static let alternatePart = try! NSRegularExpression(
        pattern: #"(?i)^\h*<\h*D\.\h*S\.\h+time\h*>\h*$"#)

    // PDF text order alone cannot distinguish a time signature from a page number.
    // Require complete, standalone markings next to the first staff. Later conflicting
    // indications, missing beat units and ranges all fall back to measuring a line.
    private static let tempoSignal = try! NSRegularExpression(
        pattern: #"(?i)(?:\bBPM\b|♩|=\h*[0-9]{2,3}\b|\b[0-9]{1,2}\h*/\h*[0-9]{1,2}\b|\b(?:rit|ritardando|rall|rallentando|accel|accelerando|rubato|a\h+tempo)\b)"#)
    private static let tempoField = try! NSRegularExpression(
        pattern: #"(?i)(?:([234])\h*/\h*4|(?:♩\h*=\h*|BPM\h*[:=]?\h*)([0-9]{2,3})|([0-9]{2,3})\h*BPM)"#)
    private static let timeSignature = try! NSRegularExpression(
        pattern: #"(?im)^\h*(?:(?:♩\h*=\h*\d{2,3}|BPM\h*[:=]?\h*\d{2,3}|\d{2,3}\h*BPM)[\h·,|]+)?([1-9]|1[0-2])\h*/\h*(2|4|8|16)(?=\h*(?:$|♩|BPM|\d+\h*BPM\b))"#)

    private static let playingCue = try! NSRegularExpression(
        pattern: #"^[\h|:]*\#(chord)(?:[\h|:]+\#(chord))*[\h|:]*$|^\h*(?:p{1,3}|f{1,3}|m[fp])\h*$"#
            + #"|(?i:\bD\.\h*[SC]\.|\b(?:intro|verse|chorus|bridge|capo|tuning|andante|allegro|adagio|moderato|swing)\b)"#
            + #"|튜닝|조율|카포|[𝄞𝄢𝄆𝄇♪♫]"#)

    func openingText(in scan: PageScan, above bottom: Int) -> (firstMark: Int, labels: [CGPoint]) {
        guard let page = text?.page(at: 0), let string = page.string else { return (bottom, []) }
        let source = string as NSString
        var start = 0, first = bottom
        var labels: [CGPoint] = []
        while start < source.length {
            let range = source.lineRange(for: NSRange(location: start, length: 0))
            start = NSMaxRange(range)
            let line = source.substring(with: range).trimmingCharacters(in: .newlines)
            let full = NSRange(line.startIndex..., in: line)
            let mark = [Self.tempoSignal, Self.playingCue, Self.navigation, Self.line].lazy
                .compactMap { $0.firstMatch(in: line, range: full) }.first
            if let mark {
                guard let p = Self.point(at: range.location + mark.range.location, page: page, scan: scan)
                else { return (0, []) }
                first = min(first, Int(p.y))
            } else if let letter = line.rangeOfCharacter(from: .letters),
                      let p = Self.point(at: range.location + NSRange(letter, in: line).location, page: page, scan: scan),
                      Int(p.y) < bottom {
                labels.append(p)
            }
        }
        return (first, labels)
    }

    private mutating func readMeter(_ string: String, on page: PDFPage, number: Int, scan: PageScan) throws {
        let source = string as NSString
        for match in Self.timeSignature.matches(in: string, range: NSRange(location: 0, length: source.length)) {
            try Task.checkCancellation()
            guard let p = Self.point(at: match.range(at: 1).location, page: page, scan: scan),
                  let index = scan.systems.firstIndex(where: { system in
                      guard let staff = system.first else { return false }
                      return p.x >= CGFloat(staff.left - 2 * staff.spacing) &&
                          p.x <= CGFloat((staff.left + staff.right) / 2) &&
                          p.y >= CGFloat(staff.top - 10 * staff.spacing) &&
                          p.y <= CGFloat(staff.bottom + staff.spacing)
                  }), let beats = Int(source.substring(with: match.range(at: 1))) else { continue }
            guard (2...4).contains(beats), source.substring(with: match.range(at: 2)) == "4",
                  observedMeter == .quarter(beats) || (number == 1 && index == 0 && observedMeter == nil)
            else { observedMeter = .unsupported; return }
            observedMeter = .quarter(beats)
        }
    }

    private mutating func readTempo(_ string: String, on page: PDFPage, number: Int, scan: PageScan) throws {
        guard number == 1 || openingTempo != nil else { return }
        let source = string as NSString
        var bpm = openingTempo?.bpm
        var beats = openingTempo?.beatsPerMeasure
        openingTempo = nil
        var through = 0
        for token in Self.tempoSignal.matches(in: string, range: NSRange(location: 0, length: source.length)) {
            if token.range.location < through { continue }
            try Task.checkCancellation()
            // A footer such as "시작 4/4" on page four must neither supply a
            // missing meter nor invalidate an otherwise clear opening tempo.
            if let text, source.substring(with: token.range) == "\(number)/\(text.pageCount)",
               let bottom = scan.systems.last?.last,
               let p = Self.point(at: token.range.location, page: page, scan: scan),
               p.y > CGFloat(bottom.bottom + 2 * bottom.spacing) { continue }
            let range = source.lineRange(for: token.range)
            through = NSMaxRange(range)
            let line = source.substring(with: range)
            let full = NSRange(location: 0, length: range.length)
            let rest = Self.tempoField.stringByReplacingMatches(in: line, range: full, withTemplate: "")
            guard rest.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "·,|"))).isEmpty,
                  let staff = scan.systems.first?.first, number == 1 else { return }
            for field in Self.tempoField.matches(in: line, range: full) {
                guard let p = Self.point(at: range.location + field.range.location, page: page, scan: scan),
                      p.x >= CGFloat(staff.left - 2 * staff.spacing),
                      p.x <= CGFloat((staff.left + staff.right) / 2),
                      p.y >= CGFloat(staff.top - 10 * staff.spacing),
                      p.y <= CGFloat(staff.bottom + staff.spacing) else { return }
                if field.range(at: 1).location != NSNotFound {
                    guard beats == nil else { return }
                    beats = Int((line as NSString).substring(with: field.range(at: 1)))
                } else {
                    guard bpm == nil else { return }
                    let digits = field.range(at: 2).location == NSNotFound ? 3 : 2
                    bpm = Int((line as NSString).substring(with: field.range(at: digits)))
                }
            }
        }
        guard let bpm, let beats else { return }
        let candidate = PrintedTempo(bpm: bpm, beatsPerMeasure: beats)
        if candidate.isValid { openingTempo = candidate }
    }

    mutating func collect(page number: Int, scan: PageScan) throws {
        guard let text, !ambiguous else { return }
        // A second scan receives only played rows. Look for conflicting signs
        // even on whole pages skipped between D.S. and the coda.
        if number > pagesRead + 1, marks.contains(where: { $0.kind == .dalSegno }) {
            for missing in (pagesRead + 1)..<number {
                try Task.checkCancellation()
                guard let page = text.page(at: missing - 1)?.pageRef,
                      let extra = PageScan(page) else { ambiguous = true; return }
                try collectPage(missing, scan: extra, text: text)
                if ambiguous { return }
            }
        }
        try collectPage(number, scan: scan, text: text)
    }

    private mutating func collectPage(_ number: Int, scan: PageScan, text: PDFDocument) throws {
        guard number == pagesRead + 1, let page = text.page(at: number - 1) else {
            ambiguous = true
            return
        }
        pagesRead = number
        for system in scan.systems {
            if let staff = system.first {
                systems.append((number, Double((staff.top + staff.bottom) / 2) / Double(scan.height)))
            }
        }
        guard let string = page.string else { return }
        try readMeter(string, on: page, number: number, scan: scan)
        try readTempo(string, on: page, number: number, scan: scan)
        let source = string as NSString
        var through = 0
        for token in Self.token.matches(in: string, range: NSRange(location: 0, length: source.length)) {
            try Task.checkCancellation()
            if token.range.location < through { continue }
            let range = source.lineRange(for: token.range)
            through = NSMaxRange(range)
            let line = source.substring(with: range).trimmingCharacters(in: .newlines)
            let full = NSRange(line.startIndex..., in: line)
            // A part labelled for the return (e.g. an alternate TAB staff) isn't a jump.
            if Self.alternatePart.firstMatch(in: line, range: full) != nil { continue }
            if let match = Self.navigation.firstMatch(in: line, range: full) {
                let kinds: [Kind] = [.segno, .toCoda, .dalSegno, .coda, .coda]
                for (index, kind) in kinds.enumerated() {
                    let field = match.range(at: index + 1)
                    guard field.location != NSNotFound else { continue }
                    let symbol = (line as NSString).substring(with: field)
                    guard let mark = Self.mark(kind, at: range.location + field.location,
                                               length: symbol.prefix(1).utf16.count,
                                               legacy: symbol == "%" || symbol == "\u{F0DE}",
                                               page: page, number: number, scan: scan),
                          marks.count < 4 else { ambiguous = true; return }
                    marks.append(mark)
                }
            } else if let match = Self.line.firstMatch(in: line, range: full) {
                let stop = match.range(at: 3).location != NSNotFound
                let kind: Kind = stop ? .fine : (match.range(at: 2).location == NSNotFound ? .daCapo : .daCapoAlFine)
                let anchor = range.location + match.range(at: stop ? 3 : 1).location
                guard let mark = Self.mark(kind, at: anchor, legacy: false, page: page, number: number, scan: scan),
                      marks.count < 2 else { ambiguous = true; return }
                marks.append(mark)
            } else {
                ambiguous = true
                return
            }
        }
    }

    private static func point(at anchor: Int, length: Int = 1, page: PDFPage, scan: PageScan) -> CGPoint? {
        // The end of a PDF line can include a newline spanning the entire
        // sheet. Locate the first letter using the text selection's own index.
        guard let cg = page.pageRef,
              let selection = page.selection(for: NSRange(location: anchor, length: length)) else { return nil }
        let frame = CGRect(origin: .zero, size: cg.visibleSize)
        let transform = cg.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true)
        let box = selection.bounds(for: page).applying(transform)
        guard !box.isEmpty, frame.contains(CGPoint(x: box.midX, y: box.midY)) else { return nil }
        return CGPoint(x: box.midX / frame.width * CGFloat(PageScan.width),
                       y: (1 - box.midY / frame.height) * CGFloat(scan.height))
    }

    private static func mark(_ kind: Kind, at anchor: Int, length: Int = 1, legacy: Bool, page: PDFPage,
                             number: Int, scan: PageScan) -> Mark? {
        guard let point = point(at: anchor, length: length, page: page, scan: scan) else { return nil }
        let daCapo = kind == .daCapo || kind == .daCapoAlFine
        let above = daCapo || kind == .fine ? 3 : 6
        let matches = scan.systems.indices.filter { i in
            guard let first = scan.systems[i].first, let last = scan.systems[i].last else { return false }
            let left = daCapo ? (first.left + first.right) / 2 : first.left
            return point.x >= CGFloat(left - first.spacing) && point.x <= CGFloat(first.right + first.spacing)
                && point.y >= CGFloat(first.top - above * first.spacing)
                && point.y <= CGFloat(last.bottom + 3 * last.spacing)
                && (!legacy || point.y < CGFloat(first.top))
        }
        guard matches.count == 1, let index = matches.first, !daCapo || index == scan.systems.indices.last,
              let staff = scan.systems[index].first else { return nil }
        return Mark(kind: kind, page: number, staffMiddle: Double((staff.top + staff.bottom) / 2) / Double(scan.height),
                    x: point.x, legacy: legacy)
    }

    struct Jump {
        let row: Int
        let pass: ClosedRange<Int>
        let coda: Int?
    }

    /// Resolve against the printed systems before expanding any ordinary repeats.
    func jump(in rows: [ScoreSlice], from first: Int, through last: Int) -> Jump? {
        guard let text, !ambiguous, pagesRead == text.pageCount, first < last, !marks.isEmpty,
              rows.allSatisfy({ $0.stack == nil }) else { return nil }
        let byPage = Dictionary(grouping: rows.indices) { rows[$0].page }
        func owners(page: Int, middle: Double) -> [Int] {
            (byPage[page] ?? []).filter { i in
                rows[i].top <= middle && middle < rows[i].bottom
            }
        }
        let located = marks.compactMap { mark in
            owners(page: mark.page, middle: mark.staffMiddle).first.map { (row: $0, mark: mark) }
        }.sorted { ($0.row, $0.mark.x) < ($1.row, $1.mark.x) }
        guard located.count == marks.count else { return nil }
        let kinds = located.map { $0.mark.kind }
        let dalSegno = kinds == [.segno, .toCoda, .dalSegno, .coda]
        // A manual cut may remove, duplicate or merge systems. Only strictly
        // unplayed systems between D.S. and the coda may have no owner.
        var previous: Int?
        for system in systems {
            let indices = owners(page: system.page, middle: system.middle)
            if indices.isEmpty, dalSegno,
               (located[2].mark.page, located[2].mark.staffMiddle) < (system.page, system.middle),
               (system.page, system.middle) < (located[3].mark.page, located[3].mark.staffMiddle) { continue }
            guard indices.count == 1, let row = indices.first,
                  previous.map({ $0 < row }) ?? (row == first) else { return nil }
            previous = row
        }
        guard previous == last else { return nil }
        if dalSegno {
            let start = located[0], exit = located[1], jump = located[2], target = located[3]
            // Some legacy music fonts expose a percent and a private-use character.
            // Accept only the matched pair above the music, never a lone percent.
            guard start.mark.legacy == target.mark.legacy, exit.row < jump.row,
                  start.row < exit.row || start.mark.x < exit.mark.x,
                  jump.row < target.row || jump.mark.x < target.mark.x else { return nil }
            return Jump(row: jump.row, pass: start.row...exit.row, coda: target.row)
        }
        guard located.last?.row == last else { return nil }
        if kinds == [.daCapo] { return Jump(row: last, pass: first...last, coda: nil) }
        guard kinds == [.fine, .daCapo] || kinds == [.fine, .daCapoAlFine],
              (first..<last).contains(located[0].row) else { return nil }
        return Jump(row: last, pass: first...located[0].row, coda: nil)
    }
}
