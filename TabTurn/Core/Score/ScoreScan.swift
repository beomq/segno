import CoreGraphics
import CoreML
import Foundation

/// TabTurn's own classifier of the ink at a barline. It was trained only on patches drawn
/// by Training/repeat_sign.py, which fixes the patch layout and the order of the answers.
struct SignReader {
    static let side = 48
    static let staffTop = 8
    static let staffHeight = 32

    private let model: RepeatSign
    // One reader belongs to one scan, including page changes.
    var context = RepeatContext()

    init() throws {
        let settings = MLModelConfiguration()
        settings.computeUnits = .cpuOnly
        model = try RepeatSign(configuration: settings)
    }

    struct Reading {
        /// Other, plain bar, repeat start, repeat end, both.
        let scores: [Float]
        var agrees = true
    }

    func read(_ patch: [Float]) throws -> Reading {
        try Self.reviewed(patch, predict: scores)
    }

    /// Recheck uncertain crops only. A reflected repeat has its dots on
    /// the opposite side, so restore its direction before pooling the views.
    static func reviewed(_ patch: [Float], predict: ([Float]) throws -> [Float]) throws -> Reading {
        let original = try predict(patch)
        guard (original.max() ?? 0) < 0.85 else { return Reading(scores: original) }
        try Task.checkCancellation()
        var moved = patch
        for y in 0..<side {
            for x in 0..<side { moved[y * side + x] = patch[y * side + side - 1 - x] }
        }
        var mirrored = try predict(moved)
        mirrored.swapAt(2, 3)
        var views = [original, mirrored]
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            try Task.checkCancellation()
            moved = [Float](repeating: 0, count: patch.count)
            for y in max(0, -dy)..<min(side, side - dy) {
                for x in max(0, -dx)..<min(side, side - dx) {
                    moved[(y + dy) * side + x + dx] = patch[y * side + x]
                }
            }
            views.append(try predict(moved))
        }
        let mean = original.indices.map { i in views.reduce(Float.zero) { $0 + $1[i] } / Float(views.count) }
        func winner(_ scores: [Float]) -> Int? { scores.indices.max { scores[$0] < scores[$1] } }
        let best = winner(mean)
        let votes = views.count { winner($0) == best }
        return Reading(scores: mean, agrees: votes * 2 >= views.count)
    }

    private func scores(_ patch: [Float]) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.side), NSNumber(value: Self.side)],
                                     dataType: .float32)
        patch.withUnsafeBytes { source in
            input.withUnsafeMutableBytes { target, _ in target.copyMemory(from: source) }
        }
        let scores = try model.prediction(patch: input).scores
        return (0..<scores.count).map { scores[$0].floatValue }
    }
}

/// A closing repeat can legitimately have no printed start. In that case
/// don't let one unstable crop send the player back across the whole piece.
struct RepeatContext {
    private var hasOpening = false

    mutating func classify(_ readings: [SignReader.Reading], atLeftEdge: Bool = false) -> RowSigns.Sign? {
        var total = [Float](repeating: 0, count: 5)
        for reading in readings {
            for (i, score) in reading.scores.enumerated() { total[i] += score }
        }
        guard let best = total.indices.max(by: { total[$0] < total[$1] }), !readings.isEmpty else { return nil }
        let sure = total[best] * 2 >= Float(readings.count)
        // No measure precedes the line opening a system. Dots to its
        // left must not send the player back or consume a previous start.
        if atLeftEdge && !(sure && (best == 2 || best == 4)) { return nil }
        if best == 0 && readings.count == 1 { return nil }
        guard best >= 2, sure else { return .bar }
        if best == 2 || atLeftEdge {
            hasOpening = true
            return .start
        }
        if !hasOpening, readings.count == 1, !readings[0].agrees { return .bar }
        hasOpening = best == 4
        return hasOpening ? .both : .end
    }
}

/// One page drawn 2000 pixels wide, where a repeat dot is about seven pixels across.
struct PageScan {
    struct Staff {
        let lines: [ClosedRange<Int>]
        let top: Int
        let bottom: Int
        let left: Int
        let right: Int
        let spacing: Int
        /// A staff has five lines; four or six are strings.
        var isTablature: Bool { lines.count != 5 }
    }

    static let width = 2000
    // Some engravers print the rules in light gray. Only long, evenly spaced
    // horizontal lines get this allowance; bars, notes and hooks stay dark.
    private static let ruleInk: UInt8 = 205
    private static let ink: UInt8 = 170

    /// What one row of the score holds. `tablature` is nil without one, else whether it has notes.
    struct Row {
        let signs: [RowSigns.Sign]
        let staved: Bool
        let tablature: Bool?
        let hasCompleteSystem: Bool
    }

    let height: Int
    /// Staves joined by the line that opens their system, top to bottom.
    private(set) var systems: [[Staff]] = []
    private let gray: [UInt8]
    let darkPixelsPerRow: [Int]

    init?(_ page: CGPDFPage) {
        guard let (pixels, height) = page.gray(width: Self.width, maxHeight: Self.width * 4) else { return nil }
        gray = pixels
        self.height = height
        var darkness = [Int](repeating: 0, count: height)
        var coverage = [Int](repeating: 0, count: height)
        pixels.withUnsafeBufferPointer { buffer in
            for y in 0..<height {
                var dark = 0, visible = 0
                for x in 0..<Self.width {
                    let value = buffer[y * Self.width + x]
                    if value < Self.ink { dark += 1 }
                    if value < Self.ruleInk { visible += 1 }
                }
                darkness[y] = dark
                // Only check local contrast on rows long enough to be rules.
                // The main page pass stays a pair of simple pixel counts.
                if visible * 5 >= Self.width * 2 && visible > dark {
                    let start = y * Self.width
                    visible = (start..<(start + Self.width)).count { Self.isRulePixel(pixels, at: $0) }
                }
                coverage[y] = visible
            }
        }
        darkPixelsPerRow = darkness
        var full = darkness.map { $0 * 2 > Self.width }
        // Recover faint rules and short final systems one line at a time. Do
        // not widen a dark line with its antialiased edges: its weight matters.
        let visible = Self.runs(coverage.map { $0 * 5 >= Self.width * 2 })
        for band in visible where !full[band].contains(true) {
            for y in band { full[y] = true }
        }
        let rules = Self.runs(full)
        let widths = rules.map { coverage[($0.lowerBound + $0.upperBound) / 2] }
        // Four or more similar rules form a staff. A row of beams below
        // a tablature can be evenly spaced too, but is thicker or shorter.
        func step(_ index: Int) -> Int { rules[index + 1].lowerBound - rules[index].lowerBound }
        func follows(_ index: Int, spacing: Int, weight: Int) -> Bool {
            let a = widths[index], b = widths[index + 1]
            let next = rules[index + 1].count
            return step(index) * 4 >= spacing * 3 && step(index) * 3 <= spacing * 4
                && min(a, b) * 3 >= max(a, b) * 2
                && min(next, weight) * 2 + 1 >= max(next, weight)
        }
        var staves: [Staff] = []
        var first = 0
        while first < rules.count - 1 {
            let spacing = step(first), weight = rules[first].count
            var last = first
            while last + 1 < rules.count, follows(last, spacing: spacing, weight: weight) { last += 1 }
            guard last - first >= 3, spacing * 100 < Self.width * 3 else { first += 1; continue }
            let lines = Array(rules[first...last])
            var left = Self.width, right = 0, shared = 0
            for x in 0..<Self.width {
                let drawn = lines.count { Self.isRulePixel(pixels, at: ($0.lowerBound + $0.upperBound) / 2 * Self.width + x) }
                if drawn >= lines.count - 1 {
                    left = min(left, x)
                    right = x
                    shared += 1
                }
            }
            // Antialiasing where unrelated segments meet can give them a
            // handful of common columns. Require half the minimum rule width.
            guard shared * 5 >= Self.width else { first = last + 1; continue }
            staves.append(Staff(lines: lines, top: rules[first].lowerBound, bottom: rules[last].upperBound,
                                left: left, right: right, spacing: spacing))
            first = last + 1
        }
        for staff in staves {
            if let above = systems.last?.last, joins(above, staff) { systems[systems.count - 1].append(staff) }
            else { systems.append([staff]) }
        }
    }

    /// Dark strokes always count. Check pale ones across their thickness,
    /// above and below horizontal rules or to the sides of a connector.
    /// An area of flat gray and its edges must not count as strokes.
    private static func isRulePixel(_ pixels: [UInt8], at i: Int, offset: Int = 6 * width) -> Bool {
        let value = pixels[i]
        if value < ink { return true }
        guard value < ruleInk else { return false }
        guard i >= offset, i + offset < pixels.count else { return true }
        return pixels[i - offset] > value + 8 && pixels[i + offset] > value + 8
    }

    /// True when a line at the left edge runs from one staff down to the next.
    private func joins(_ upper: Staff, _ lower: Staff) -> Bool {
        let left = min(upper.left, lower.left)
        let rows = lower.top - upper.bottom + 1
        let columns = max(0, left - 2)...min(Self.width - 1, left + 3 * upper.spacing)
        return columns.contains { x in
            let offset = min(6, x, Self.width - 1 - x)
            let joined = (upper.bottom...lower.top).count { y in
                Self.isRulePixel(gray, at: y * Self.width + x, offset: offset)
            }
            return joined * 100 >= rows * 95
        }
    }

    private static func runs(_ mask: [Bool]) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start: Int?
        for (index, set) in mask.enumerated() {
            if set { start = start ?? index }
            else if let from = start { runs.append(from...index - 1); start = nil }
        }
        if let from = start { runs.append(from...mask.count - 1) }
        return runs
    }

    private func isDark(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && x < Self.width && y >= 0 && y < height && gray[y * Self.width + x] < Self.ink
    }

    func opening(using directions: PrintedDirections) -> PageGeometry.Opening {
        guard let staff = systems.first?.first, staff.top > 8 * staff.spacing else { return .untrimmed }
        let space = staff.spacing, width = Self.width
        var bands: [ClosedRange<Int>] = []
        for run in Self.runs(darkPixelsPerRow.prefix(staff.top).map { $0 > 0 }) {
            if let last = bands.last, run.lowerBound - last.upperBound <= max(2, space / 4) {
                bands[bands.count - 1] = last.lowerBound...run.upperBound
            } else { bands.append(run) }
        }
        func extent(_ band: ClosedRange<Int>, inset: Int = 0) -> Range<Int> {
            var left = width, right = 0
            for y in band {
                let row = gray[(y * width + inset)..<((y + 1) * width - inset)]
                if let x = row.firstIndex(where: { $0 < Self.ink }) { left = min(left, x - y * width) }
                if let x = row.lastIndex(where: { $0 < Self.ink }) { right = max(right, x - y * width + 1) }
            }
            return min(left, right)..<right
        }
        func centered(_ span: Range<Int>) -> Bool {
            abs(span.lowerBound + span.upperBound - width) <= width / 6
        }
        guard let title = bands.firstIndex(where: { band in
            guard band.count >= max(width / 50, 2 * space), band.lowerBound < height / 4,
                  band.upperBound < staff.top - 6 * space else { return false }
            let span = extent(band, inset: width / 8)
            return centered(span) && (width / 16...width * 2 / 3).contains(span.count)
        }) else { return .untrimmed }
        let text = directions.openingText(in: self, above: staff.top)
        func hasLabel(_ band: ClosedRange<Int>, in span: Range<Int>) -> Bool {
            text.labels.contains { band.contains(Int($0.y)) && span.contains(Int($0.x)) }
        }
        let heading = extent(bands[title], inset: width / 8)
        guard text.firstMark > bands[title].upperBound,
              hasLabel(bands[title], in: heading) || heading.count >= width / 4 else { return .untrimmed }
        var last = bands[title]
        var next = staff.top
        for band in bands.dropFirst(title + 1) {
            let span = extent(band)
            let byline = centered(span) && span.count <= width / 4
            let credits = span.lowerBound > width / 2 ||
                (span.count > width * 3 / 4 && extent(band, inset: width * 2 / 5).isEmpty)
            guard band.upperBound < min(text.firstMark, staff.top - 8 * space), hasLabel(band, in: span),
                  band.lowerBound - last.upperBound <= bands[title].count,
                  band.count < bands[title].count, span.count >= 3 * space, byline || credits else {
                next = band.lowerBound
                break
            }
            last = band
        }
        let padding = min((next - last.upperBound) / 2, next == staff.top ? 3 * space : space)
        guard padding > 0 else { return .untrimmed }
        return PageGeometry.Opening(top: Double(next - padding) / Double(height),
                                    staffBottom: Double(staff.bottom + 1) / Double(height))
    }

    /// Columns inked from the top line to the bottom line. Strokes closer than a staff
    /// space belong to one sign, such as the thick and thin stroke of a repeat.
    private func bars(_ staff: Staff) -> [ClosedRange<Int>] {
        let rows = staff.bottom - staff.top + 1
        var solid = [Bool](repeating: false, count: Self.width)
        for x in max(0, staff.left - 2)...min(Self.width - 1, staff.right + 2) {
            let inked = (staff.top...staff.bottom).count { isDark(x, $0) }
            solid[x] = inked * 100 >= rows * 92
        }
        var signs: [ClosedRange<Int>] = []
        for stroke in Self.runs(solid) {
            if let last = signs.last, (stroke.lowerBound - last.upperBound) * 5 <= staff.spacing * 4 {
                signs[signs.count - 1] = last.lowerBound...stroke.upperBound
            } else {
                signs.append(stroke)
            }
        }
        return signs
    }

    /// The square around a barline as ink from 0 (paper) to 1, scaled so the staff's outer
    /// lines land on the rows the classifier was trained with.
    private func patch(_ staff: Staff, _ bar: ClosedRange<Int>) -> [Float] {
        let side = SignReader.side
        let scale = Double(staff.bottom - staff.top) / Double(SignReader.staffHeight)
        let left = Double(bar.lowerBound + bar.upperBound) / 2 - Double(side) / 2 * scale
        let top = Double(staff.top) - Double(SignReader.staffTop) * scale
        func edge(_ origin: Double, _ index: Int) -> Int { Int((origin + Double(index) * scale).rounded(.down)) }
        var patch = [Float](repeating: 0, count: side * side)
        for row in 0..<side {
            let y0 = edge(top, row), y1 = max(y0 + 1, edge(top, row + 1))
            for column in 0..<side {
                let x0 = edge(left, column), x1 = max(x0 + 1, edge(left, column + 1))
                var sum = 0
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        sum += x >= 0 && x < Self.width && y >= 0 && y < height ? Int(gray[y * Self.width + x]) : 255
                    }
                }
                patch[row * side + column] = 1 - Float(sum) / Float(255 * (y1 - y0) * (x1 - x0))
            }
        }
        return patch
    }

    /// Left ends of volta brackets above a staff: a thin rule at least two staff heights
    /// long whose left end drops toward the staff. A beam is as long but much thicker.
    private func brackets(above staff: Staff, from top: Int) -> [Int] {
        let space = staff.spacing
        var found: [Int] = []
        for y in max(top, staff.top - 9 * space)..<max(top, staff.top - space) {
            var x = staff.left
            while x <= staff.right {
                guard isDark(x, y) else { x += 1; continue }
                var end = x
                while end < staff.right, isDark(end + 1, y) { end += 1 }
                defer { x = end + 1 }
                guard end - x >= 8 * space, !found.contains(where: { abs($0 - x) <= space }) else { continue }
                func drop(_ column: Int) -> Int {
                    var length = 0
                    while isDark(column, y + length) { length += 1 }
                    return length
                }
                let hook = (x - 1...x + 3).map(drop).max() ?? 0
                guard hook * 5 >= space * 6 else { continue }
                // A scan through the bottom of a thick beam sees only a thin strip
                // below it. Measure both ways and tolerate isolated crossing stems.
                let thin = (3...7).count { offset in
                    let column = x + offset * space
                    var start = y
                    while isDark(column, start - 1) { start -= 1 }
                    return (y - start + drop(column)) * 10 <= space * 3
                }
                if thin >= 3 { found.append(x) }
            }
        }
        return found
    }

    /// True when anything but lines and barlines is printed on the tablature.
    private func hasNotes(_ staff: Staff, bars: [ClosedRange<Int>]) -> Bool {
        let half = staff.spacing / 2
        var skipped = Set<Int>()
        for bar in bars { skipped.formUnion(bar.lowerBound - 2...bar.upperBound + 2) }
        // The letters TAB stand where a clef would.
        let columns = (staff.left + (staff.right - staff.left) / 20...staff.right).filter { !skipped.contains($0) }
        var inked = 0
        for y in staff.top - half...staff.bottom + half
        where !staff.lines.contains(where: { $0.lowerBound - 1...$0.upperBound + 1 ~= y }) {
            inked += columns.count { isDark($0, y) }
            if inked > 12 { return true }
        }
        return false
    }

    /// The signs of one system, left to right. Brackets are searched no higher than `ceiling`.
    private func signs(of system: [Staff], candidates: [[ClosedRange<Int>]],
                       below ceiling: Int, reader: inout SignReader?) throws -> (signs: [RowSigns.Sign], closed: Bool) {
        guard let first = system.first, let left = system.map(\.left).min() else { return ([], false) }
        let space = first.spacing
        var found: [(x: Int, sign: RowSigns.Sign)] = brackets(above: first, from: ceiling).map {
            // A bracket that starts at a barline belongs after it.
            ($0 + space, .ending)
        }
        for bar in candidates[0] {
            try Task.checkCancellation()
            let x = (bar.lowerBound + bar.upperBound) / 2
            // Read this candidate itself. A nearby stem can also fall within a
            // space of the previous repeat, which must not get a second vote.
            func distance(_ stroke: ClosedRange<Int>) -> Int {
                max(0, stroke.lowerBound - x, x - stroke.upperBound)
            }
            var matching = [bar]
            for bars in candidates.dropFirst() {
                guard let nearest = bars.min(by: { distance($0) < distance($1) }),
                      distance(nearest) <= space else { break }
                matching.append(nearest)
            }
            guard matching.count == system.count else { continue }
            var classifier = try reader ?? SignReader()
            // A barline crosses every staff of its system; a stem does not.
            let readings = try zip(system, matching).map { staff, same in
                try Task.checkCancellation()
                return try classifier.read(patch(staff, same))
            }
            let sign = classifier.context.classify(readings, atLeftEdge: x * 2 < left * 2 + space * 3)
            reader = classifier
            if let sign { found.append((x, sign)) }
        }
        // A courtesy meter (e.g. the 5/4 before bar 55 in 수평선) can occupy
        // the last staff-height of ink after the closing bar.
        let closed = found.contains {
            $0.x >= first.right - 4 * space && $0.sign != .ending && $0.sign != .start
        }
        return (found.sorted { $0.x < $1.x }.map(\.sign), closed)
    }

    /// The row between two heights of the page (0...1). A system is read with the row its
    /// top staff lies in, even when a boundary cuts it; its notes count for every row it touches.
    func row(top: Double, bottom: Double, reader: inout SignReader?) throws -> Row {
        try Task.checkCancellation()
        let range = Int(top * Double(height))..<Int(bottom * Double(height))
        func inside(_ staff: Staff) -> Bool { range.contains((staff.top + staff.bottom) / 2) }
        var cachedBars: [Int: [ClosedRange<Int>]] = [:]
        func barRanges(_ staff: Staff) -> [ClosedRange<Int>] {
            if let cached = cachedBars[staff.top] { return cached }
            let found = bars(staff)
            cachedBars[staff.top] = found
            return found
        }
        var signs: [RowSigns.Sign] = []
        var closed = false
        var ceiling = range.lowerBound
        for system in systems {
            guard let first = system.first, let last = system.last, inside(first) else { continue }
            let result = try self.signs(of: system, candidates: system.map(barRanges), below: ceiling, reader: &reader)
            signs += result.signs
            closed = result.closed && inside(last)
            ceiling = last.bottom + last.spacing
        }
        let touching = systems.filter { $0.contains(where: inside) }
        let tablatures = touching.compactMap { $0.last(where: \.isTablature) }
        return Row(signs: signs, staved: !touching.isEmpty,
                   tablature: tablatures.isEmpty ? nil : tablatures.contains { hasNotes($0, bars: barRanges($0)) },
                   hasCompleteSystem: touching.count == 1 && closed)
    }
}

enum ScoreScan {
    /// The signs of every row, given in printed order. A row joined from several pieces is
    /// not read. When most rows have tablature, a row without notes on it is one the player
    /// sits out; so is text between two systems of a page, but not a title or a footer.
    static func read(_ rows: [ScoreSlice], in document: CGPDFDocument, source: URL? = nil) throws -> [RowSigns] {
        try scan(rows, paper: nil, in: document, source: source).signs
    }

    /// Fresh imports and explicit rescans may change the proposed boundaries.
    /// Reading repeats on an edited score must use the supplied rows verbatim.
    static func analyze(_ pages: [ScoreSlice], paper: [PageGeometry], in document: CGPDFDocument,
                        source: URL? = nil) throws -> (rows: [ScoreSlice], signs: [RowSigns]) {
        try scan(pages, paper: paper, in: document, source: source)
    }

    private static func scan(_ input: [ScoreSlice], paper: [PageGeometry]?, in document: CGPDFDocument,
                             source: URL?) throws -> (rows: [ScoreSlice], signs: [RowSigns]) {
        try Task.checkCancellation()
        var directions = PrintedDirections(source: source)
        var opening: PageGeometry.Opening?
        var reader: SignReader?
        var open: (page: Int, scan: PageScan)?
        var read: [(page: Int, row: PageScan.Row)?] = []
        var rows: [ScoreSlice] = []
        for section in input {
            try Task.checkCancellation()
            if section.stack == nil, open?.page != section.page {
                open = nil
                open = document.page(at: section.page).flatMap(PageScan.init).map { (section.page, $0) }
                if let open { try directions.collect(page: section.page, scan: open.scan) }
                if paper != nil, section.page == 1 { opening = open?.scan.opening(using: directions) }
            }
            let scan = section.stack == nil && open?.page == section.page ? open?.scan : nil
            let parts = paper.map { PDFLayout.suggestedRows(section, paper: $0, scan: scan) } ?? [section]
            for row in parts {
                rows.append(row)
                guard let scan else { read.append(nil); continue }
                read.append((row.page, try scan.row(top: row.top, bottom: row.bottom, reader: &reader)))
            }
        }
        let tabbed = read.count { $0?.row.tablature != nil } * 2 >= max(1, read.count { $0?.row.staved == true })
        var music: [Int: (first: Int, last: Int)] = [:]
        for (index, entry) in read.enumerated() {
            try Task.checkCancellation()
            guard let entry, entry.row.staved else { continue }
            music[entry.page] = (music[entry.page]?.first ?? index, index)
        }
        var results = try read.enumerated().map { index, entry in
            try Task.checkCancellation()
            guard let entry else { return RowSigns() }
            let between = music[entry.page].map { $0.first < index && index < $0.last } ?? false
            let rests = entry.row.staved ? entry.row.tablature != true : between
            let margin = !entry.row.staved && !between && music[entry.page] != nil
            return RowSigns(signs: entry.row.signs, rests: tabbed && rests, isPageMargin: margin,
                            hasCompleteSystem: entry.row.hasCompleteSystem)
        }
        if let first = read.firstIndex(where: { $0?.row.staved == true }),
           let last = read.lastIndex(where: { $0?.row.staved == true }),
           let jump = directions.jump(in: rows, from: first, through: last) {
            results[jump.row].returnPass = jump.pass
            results[jump.row].resumeAtCoda = jump.coda
            if let coda = jump.coda {
                // A destination or jump can fall halfway through a line. Never
                // use its full measure count to time a partial visit.
                for i in [jump.row, jump.pass.lowerBound, jump.pass.upperBound, coda] {
                    results[i].mayPlayPartialLine = true
                }
            }
        }
        if !results.isEmpty {
            results[0].opening = opening
            results[0].openingTempo = directions.tempo
            results[0].printedMeter = directions.meter
        }
        return (rows, results)
    }
}
