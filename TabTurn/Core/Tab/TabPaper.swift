import CoreGraphics
import CoreText
import Foundation

/// Tab with note lengths and words, laid out in rows for one width. It is drawn in black on white:
/// night paper turns the finished picture around, as it does for a PDF.
struct TabPaper: Sendable {
    /// One played beat or sung syllable: when it sounds within its bar (0..<1) and where it stands.
    struct Place: Equatable, Sendable { let visit: Int, from: Double, to: Double, row: Int, marks: [Mark] }
    /// A tied note goes on sounding. Nothing is plucked there.
    struct Mark: Equatable, Sendable { let text: String, center: CGPoint, size: CGFloat, isWord: Bool, isTied: Bool }
    struct Style: Equatable, Sendable {
        let gap: CGFloat, digit: CGFloat, word: CGFloat, margin: CGFloat, most: Int, room: CGFloat
        static func fitting(_ width: CGFloat) -> Style {
            width < 600 ? .init(gap: 14, digit: 15, word: 14, margin: 14, most: 2, room: 17)
                : .init(gap: 17, digit: 19, word: 17, margin: 26, most: 4, room: 21)
        }
    }
    struct Row: Sendable { fileprivate(set) var bars: [Bar] = [], top: CGFloat = 0, height: CGFloat = 0, staff: CGFloat = 0, word: CGFloat = 0 }
    struct Bar: Sendable {
        let visit: Int, number: Int, info: TabTune.Bar, beats: [(at: Double, beat: TabTune.Beat)]
        fileprivate(set) var words: [Word] = [], head: CGFloat = 0, x: CGFloat = 0, width: CGFloat = 0
        fileprivate var onsets: [Double] = [], spots: [CGFloat] = [], need: CGFloat = 0
        /// Where a moment of the bar stands, in quarter notes from its start.
        func x(at time: Double) -> CGFloat {
            guard let next = onsets.firstIndex(where: { $0 > time + 1e-9 }) else { return x + width }
            guard next > 0 else { return x + spots[0] }
            let part = CGFloat((time - onsets[next - 1]) / (onsets[next] - onsets[next - 1]))
            return x + spots[next - 1] + (spots[next] - spots[next - 1]) * part
        }
    }
    struct Word: Sendable { let text: String, at: Double, end: Double, isHeld: Bool, starts: Bool }

    let style: Style, strings: Int, width: CGFloat, title: String, tempo: Double
    /// Room above the first row for the title and the tempo.
    static let heading: CGFloat = 58
    private(set) var rows: [Row] = [], places: [Place] = [], height: CGFloat = 0

    init(_ tune: TabTune, track: Int, words singer: Int?, width: CGFloat) {
        let style = Style.fitting(width), room = width - 2 * style.margin
        self.style = style
        self.width = width
        strings = tune.tracks[track].tuning.count
        title = tune.title
        tempo = tune.tempos.first?.value ?? TabTune.usualTempo
        let visits = tune.visits, sung = singer.map { Self.words(of: tune.tracks[$0], in: tune, visits: visits) } ?? [:]
        var bars: [Bar] = []
        for (index, visit) in visits.enumerated() {
            let info = tune.bars[visit.bar]
            var at = 0.0
            let beats = tune.tracks[track].bars[visit.bar].compactMap { beat -> (Double, TabTune.Beat)? in
                defer { at += beat.length }
                return at < info.length - 1e-6 ? (at, beat) : nil
            }
            var bar = Bar(visit: index, number: visit.bar + 1, info: info, beats: beats)
            bar.words = sung[index] ?? []
            let last = index > 0 ? tune.bars[visits[index - 1].bar] : nil
            bar.head = (last.map { $0.beats != info.beats || $0.unit != info.unit } ?? true ? style.gap * 2.2 : 0) + (info.startsRepeat ? 10 : 0)
            bar.space(style)
            bars.append(bar)
        }
        var used: CGFloat = 0
        for (index, bar) in bars.enumerated() {
            let jumps = index > 0 && visits[index].bar != visits[index - 1].bar + 1
            if rows.isEmpty || jumps || bar.info.startsRepeat || rows[rows.count - 1].bars.count == style.most || used + bar.need + bar.head > room {
                rows.append(Row())
                used = 0
            }
            rows[rows.count - 1].bars.append(bar)
            used += bar.need + bar.head
        }
        var y = Self.heading
        for r in rows.indices {
            let heads = rows[r].bars.reduce(0) { $0 + $1.head }, plain = rows[r].bars.reduce(0) { $0 + $1.need }
            // Every row fills the line. Only a short last one keeps its natural width.
            let stretch = r == rows.count - 1 && plain < room * 0.6 ? 1.3 : (room - heads) / max(1, plain)
            var x = style.margin
            for b in rows[r].bars.indices {
                rows[r].bars[b].place(at: x, stretch: stretch)
                x += rows[r].bars[b].width
            }
            // Words that still do not fit get smaller, never on top of each other.
            rows[r].word = rows[r].bars.contains { !$0.words.isEmpty } ? style.word * min(1, max(0.6, stretch)) : 0
            rows[r].top = y
            rows[r].staff = y + 26 + (rows[r].word > 0 ? style.word * 1.55 : 0)
            rows[r].height = rows[r].staff - y + CGFloat(strings - 1) * style.gap + 44
            y += rows[r].height
        }
        height = y
        for (r, row) in rows.enumerated() {
            for bar in row.bars {
                let length = bar.info.length
                for (at, beat) in bar.beats {
                    let marks = beat.notes.map { note in
                        Mark(text: Self.label(note), center: CGPoint(x: bar.x(at: at), y: line(note.string, in: row)), size: note.tied ? style.digit * 0.8 : style.digit, isWord: false, isTied: note.tied)
                    }
                    places.append(.init(visit: bar.visit, from: at / length, to: min(1, (at + beat.length) / length), row: r, marks: marks))
                }
                for word in bar.words where word.starts {
                    let mark = Mark(text: word.text, center: CGPoint(x: bar.x(at: word.at), y: row.staff - style.word * 1.05), size: row.word, isWord: true, isTied: false)
                    places.append(.init(visit: bar.visit, from: word.at / length, to: min(1, word.end / length), row: r, marks: [mark]))
                }
            }
        }
    }

    /// The printed number of a bar, which a repeat plays again.
    func number(of visit: Int) -> Int? { rows.lazy.flatMap(\.bars).first { $0.visit == visit }?.number }
    private static func label(_ note: TabTune.Note) -> String { note.dead ? "×" : note.tied ? "(\(note.fret))" : "\(note.fret)" }
    private func line(_ string: Int, in row: Row) -> CGFloat { row.staff + CGFloat(strings - 1 - string) * style.gap }

    /// The words of one track at their own times. A tied note holds its syllable, also into the next bar.
    private static func words(of track: TabTune.Track, in tune: TabTune, visits: [TabTune.Visit]) -> [Int: [Word]] {
        var found: [Int: [Word]] = [:], held: (text: String, visit: Int, index: Int)?
        for (index, visit) in visits.enumerated() {
            let length = tune.bars[visit.bar].length
            var at = 0.0
            for beat in track.bars[visit.bar] where at < length - 1e-6 {
                let end = min(length, at + beat.length)
                let text = beat.words.indices.contains(visit.pass - 1) && !beat.words[visit.pass - 1].isEmpty ? beat.words[visit.pass - 1] : beat.words.first { !$0.isEmpty } ?? ""
                if !text.isEmpty {
                    found[index, default: []].append(.init(text: text, at: at, end: end, isHeld: beat.length > 1, starts: true))
                    held = (text, index, found[index]!.count - 1)
                } else if let now = held, !beat.isRest, beat.notes.allSatisfy(\.tied) {
                    if now.visit == index {
                        let word = found[index]![now.index]
                        found[index]![now.index] = .init(text: word.text, at: word.at, end: end, isHeld: true, starts: word.starts)
                    } else {
                        found[index, default: []].append(.init(text: "", at: at, end: end, isHeld: true, starts: false))
                        held = (now.text, index, found[index]!.count - 1)
                    }
                } else { held = nil }
                at += beat.length
            }
        }
        return found
    }

    private static func line(_ text: String, _ size: CGFloat, bold: Bool, _ color: CGColor) -> (CTLine, CGFloat) {
        let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, "ko" as CFString)!
        let features = [[kCTFontFeatureTypeIdentifierKey: kNumberSpacingType, kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector]] as CFArray
        let font = CTFontCreateCopyWithAttributes(base, size, nil, CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: features] as CFDictionary))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font, kCTForegroundColorAttributeName as NSAttributedString.Key: color]))
        return (line, CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    static func measure(_ text: String, _ size: CGFloat) -> CGFloat { line(text, size, bold: false, CGColor(gray: 0, alpha: 1)).1 }

    /// `point` is the middle of the text, or its left end.
    static func write(_ text: String, _ size: CGFloat, bold: Bool, _ color: CGColor, at point: CGPoint, centered: Bool = true, in c: CGContext) {
        let (line, width) = line(text, size, bold: bold, color)
        c.saveGState()
        c.translateBy(x: centered ? point.x - width / 2 : point.x, y: point.y + size * 0.355)
        c.scaleBy(x: 1, y: -1)
        c.textPosition = .zero
        CTLineDraw(line, c)
        c.restoreGState()
    }

    private static var ink: CGColor { CGColor(gray: 0.07, alpha: 1) }
    private static var rule: CGColor { CGColor(gray: 0.68, alpha: 1) }
    private static var quiet: CGColor { CGColor(gray: 0.45, alpha: 1) }

    /// Draws the title and the given rows. The origin is the top left corner of the whole sheet.
    func draw(_ range: Range<Int>, title shown: Bool, in c: CGContext) {
        if shown {
            Self.write(title, 17, bold: true, Self.ink, at: CGPoint(x: width / 2, y: 26), in: c)
            Self.write("♩ = \(Int(tempo.rounded()))", 12, bold: false, Self.quiet, at: CGPoint(x: style.margin, y: 40), centered: false, in: c)
        }
        for row in rows[range] { draw(row, in: c) }
    }

    private func draw(_ row: Row, in c: CGContext) {
        let y0 = row.staff, y1 = y0 + CGFloat(strings - 1) * style.gap, left = row.bars[0].x, right = row.bars.last!.x + row.bars.last!.width
        c.setStrokeColor(Self.rule); c.setLineWidth(0.8)
        for s in 0..<strings { let y = y0 + CGFloat(s) * style.gap; c.move(to: CGPoint(x: left, y: y)); c.addLine(to: CGPoint(x: right, y: y)) }
        c.strokePath()
        c.setStrokeColor(Self.ink); c.setFillColor(Self.ink)
        func stroke(_ x: CGFloat, _ w: CGFloat) { c.setLineWidth(w); c.move(to: CGPoint(x: x, y: y0)); c.addLine(to: CGPoint(x: x, y: y1)); c.strokePath() }
        func dots(_ x: CGFloat) { for f in [0.32, 0.68] { c.fillEllipse(in: CGRect(x: x - 1.7, y: y0 + (y1 - y0) * f - 1.7, width: 3.4, height: 3.4)) } }
        for (n, bar) in row.bars.enumerated() {
            Self.write("\(bar.number)", 10, bold: false, Self.quiet, at: CGPoint(x: bar.x + (n == 0 ? 0 : 3), y: row.top + 15), centered: false, in: c)
            if bar.info.startsRepeat { stroke(bar.x + 1.5, 3); stroke(bar.x + 5.5, 1); dots(bar.x + 10) } else { stroke(bar.x, 1) }
            let end = bar.x + bar.width
            if bar.info.repeats > 1 { stroke(end - 1.5, 3); stroke(end - 5.5, 1); dots(end - 10) } else { stroke(end, 1) }
            if bar.head >= style.gap {
                let x = bar.x + bar.head - style.gap * 1.1, m = (y0 + y1) / 2
                Self.write("\(bar.info.beats)", style.gap * 1.35, bold: true, Self.ink, at: CGPoint(x: x, y: m - style.gap * 0.72), in: c)
                Self.write("\(bar.info.unit)", style.gap * 1.35, bold: true, Self.ink, at: CGPoint(x: x, y: m + style.gap * 0.72), in: c)
            }
            for word in bar.words { draw(word, of: bar, row, in: c) }
            for (at, beat) in bar.beats {
                if beat.isRest {
                    // A bar of rest is counted as a whole: its sign stands in the middle.
                    let whole = bar.beats.count == 1
                    rest(whole ? .init(value: 1) : beat, whole ? bar.x + (bar.head + bar.width) / 2 : bar.x(at: at), (y0 + y1) / 2, y0, in: c)
                }
                for note in beat.notes {
                    let text = Self.label(note), size = note.tied ? style.digit * 0.8 : style.digit, w = Self.measure(text, size)
                    let p = CGPoint(x: bar.x(at: at), y: line(note.string, in: row))
                    c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: p.x - w / 2 - 1.5, y: p.y - size * 0.42, width: w + 3, height: size * 0.84))
                    Self.write(text, size, bold: true, note.tied ? Self.quiet : Self.ink, at: p, in: c)
                    c.setFillColor(Self.ink)
                }
            }
            rhythm(bar, y1 + 9, in: c)
        }
    }

    private func draw(_ word: Word, of bar: Bar, _ row: Row, in c: CGContext) {
        let y = row.staff - style.word * 1.05, x = bar.x(at: word.at)
        var from = bar.x + 4
        if word.starts {
            Self.write(word.text, row.word, bold: false, Self.ink, at: CGPoint(x: x, y: y), in: c)
            from = x + Self.measure(word.text, row.word) / 2 + 4
        }
        // A held syllable gets a line for as long as it is held.
        let to = (word.end > bar.info.length - 1e-6 ? bar.x + bar.width : bar.x(at: word.end)) - row.word * 0.7
        guard word.isHeld, to - from > 5 else { return }
        c.setStrokeColor(Self.quiet); c.setLineWidth(1.1)
        c.move(to: CGPoint(x: from, y: y)); c.addLine(to: CGPoint(x: to, y: y)); c.strokePath()
        c.setStrokeColor(Self.ink)
    }

    private func rhythm(_ bar: Bar, _ y: CGFloat, in c: CGContext) {
        let foot = y + 20, group = bar.info.unit == 8 && bar.info.beats % 3 == 0 ? 1.5 : 1.0
        func tails(_ beat: TabTune.Beat) -> Int { beat.value >= 8 && !beat.isRest ? beat.value.trailingZeroBitCount - 2 : 0 }
        var groups: [[(beat: TabTune.Beat, x: CGFloat)]] = [], last = -1
        for (at, beat) in bar.beats {
            let g = Int((at + 1e-6) / group), x = bar.x(at: at)
            if tails(beat) > 0, g == last { groups[groups.count - 1].append((beat, x)) } else { groups.append([(beat, x)]) }
            last = tails(beat) > 0 ? g : -1
        }
        for g in groups {
            for (beat, x) in g where !beat.isRest && beat.value > 1 {
                c.setLineWidth(1.2); c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: beat.value == 2 ? y + 9 : foot)); c.strokePath()
            }
            for (beat, x) in g where !beat.isRest {
                for d in 0..<beat.dots { c.fillEllipse(in: CGRect(x: x + 4 + CGFloat(d) * 4, y: beat.value <= 2 ? y + 3 : beat.value > 4 ? y + 4 : foot - 3, width: 2.8, height: 2.8)) }
            }
            let beams = g.map { tails($0.beat) }
            for k in 0..<(beams.max() ?? 0) {
                let b = foot - CGFloat(k) * 5
                if g.count == 1 {
                    c.setLineWidth(1.7); c.move(to: CGPoint(x: g[0].x, y: b))
                    c.addQuadCurve(to: CGPoint(x: g[0].x + 7, y: b - 9), control: CGPoint(x: g[0].x + 7, y: b - 3)); c.strokePath()
                    continue
                }
                for i in g.indices where beams[i] > k {
                    if i + 1 < g.count, beams[i + 1] > k { c.fill(CGRect(x: g[i].x - 0.6, y: b - 1.6, width: g[i + 1].x - g[i].x + 1.2, height: 3.2)) }
                    else if i == 0 || beams[i - 1] <= k { c.fill(CGRect(x: i == 0 ? g[i].x : g[i].x - 6, y: b - 1.6, width: 6, height: 3.2)) }
                }
            }
        }
        var i = 0
        while i < bar.beats.count {
            let tuplet = bar.beats[i].beat.tuplet, n = tuplet.notes
            guard n != tuplet.inTimeOf else { i += 1; continue }
            var j = i, sum = 0.0
            let whole = bar.beats[i].beat.length * Double(n)
            while j < bar.beats.count, bar.beats[j].beat.tuplet == tuplet, sum < whole - 1e-6 { sum += bar.beats[j].beat.length; j += 1 }
            let a = bar.x(at: bar.beats[i].at), b = bar.x(at: bar.beats[j - 1].at), m = (a + b) / 2, z = foot + 9
            c.setLineWidth(0.9)
            c.move(to: CGPoint(x: a - 2, y: z - 4)); c.addLine(to: CGPoint(x: a - 2, y: z)); c.addLine(to: CGPoint(x: m - 7, y: z))
            c.move(to: CGPoint(x: m + 7, y: z)); c.addLine(to: CGPoint(x: b + 2, y: z)); c.addLine(to: CGPoint(x: b + 2, y: z - 4)); c.strokePath()
            Self.write("\(n)", 11, bold: true, Self.ink, at: CGPoint(x: m, y: z), in: c)
            i = j
        }
    }

    private func rest(_ beat: TabTune.Beat, _ x: CGFloat, _ m: CGFloat, _ y0: CGFloat, in c: CGContext) {
        let g = style.gap
        c.setLineCap(.round); defer { c.setLineCap(.butt) }
        func curve(_ w: CGFloat, _ from: CGPoint, _ to: CGPoint, _ a: CGPoint, _ b: CGPoint? = nil) {
            c.setLineWidth(g * w); c.move(to: from)
            if let b { c.addCurve(to: to, control1: a, control2: b) } else { c.addQuadCurve(to: to, control: a) }
            c.strokePath()
        }
        func p(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + g * dx, y: m + g * dy) }
        switch beat.value {
        case 1: c.fill(CGRect(x: x - g * 0.45, y: y0 + g, width: g * 0.9, height: g * 0.38))
        case 2: c.fill(CGRect(x: x - g * 0.45, y: y0 + g * 1.62, width: g * 0.9, height: g * 0.38))
        case 4:
            curve(0.16, p(-0.18, -0.95), p(0.2, -0.42), p(0.01, -0.68))
            curve(0.27, p(0.16, -0.4), p(0.02, 0.16), p(-0.32, -0.06))
            curve(0.13, p(0.02, 0.16), p(0.26, 0.5), p(0.14, 0.33))
            curve(0.13, p(0.26, 0.5), p(0.04, 0.98), p(-0.3, 0.3), p(-0.3, 0.72))
        default:
            for k in 0..<(beat.value.trailingZeroBitCount - 2) {
                let dy = -0.45 + CGFloat(k) * 0.55, dx = CGFloat(k) * -0.13
                c.fillEllipse(in: CGRect(x: x + g * (dx - 0.36), y: m + g * (dy - 0.15), width: g * 0.32, height: g * 0.32))
                curve(0.1, p(dx - 0.22, dy + 0.12), p(dx + 0.26, dy - 0.1), p(dx + 0.06, dy + 0.14))
            }
            curve(0.11, p(0.26, -0.55), p(-0.08, 0.75), p(0.09, 0.1))
        }
        for d in 0..<beat.dots { c.fillEllipse(in: CGRect(x: x + g * 0.5 + CGFloat(d) * 4, y: m - 1.5, width: 3, height: 3)) }
    }
}

private extension TabPaper.Bar {
    /// The least width in which neither digits nor words touch, with more room for longer notes.
    mutating func space(_ style: TabPaper.Style) {
        let length = info.length
        var times = beats.map(\.at) + words.filter(\.starts).map(\.at) + [0]
        times.sort()
        for t in times where onsets.last.map({ t > $0 + 1e-6 }) ?? true { onsets.append(t) }
        onsets.append(length)
        func word(_ t: Double) -> CGFloat? { words.first { $0.starts && abs($0.at - t) < 1e-6 }.map { TabPaper.measure($0.text, style.word) } }
        var digitEnd: CGFloat = 0, wordEnd: CGFloat = 0
        for (k, t) in onsets.enumerated() {
            // The time signature already keeps the first note away from the line.
            var x = k == 0 ? style.room * 0.5 + (head > 0 ? 0 : 6) : spots[k - 1] + style.room * 1.35 * CGFloat(pow(t - onsets[k - 1], 0.55))
            if k + 1 < onsets.count {
                if beats.contains(where: { abs($0.at - t) < 1e-6 }) { x = max(x, digitEnd); digitEnd = x + style.room }
                if let w = word(t) { x = max(x, wordEnd + w / 2 + 2); wordEnd = x + w / 2 + 3; digitEnd = max(digitEnd, x + (digitEnd > x ? style.room : 0)) }
            } else { x = max(x, digitEnd - style.room * 0.3, wordEnd + 3) }
            spots.append(x)
        }
        need = spots.last ?? 0
    }

    mutating func place(at left: CGFloat, stretch: CGFloat) {
        x = left
        width = need * stretch + head
        spots = spots.map { $0 * stretch + head }
    }
}
