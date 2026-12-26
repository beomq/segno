import CoreGraphics
import Foundation

/// Vertical coordinates in the visible, rotated crop box. Computed on import,
/// not when browsing the library or saving a new order.
struct PageGeometry: Codable, Hashable, Sendable {
    struct Opening: Codable, Hashable, Sendable {
        let top: Double
        let staffBottom: Double

        static let untrimmed = Opening(top: 0, staffBottom: 0)
    }

    let aspect: Double
    let rows: [Double]
    let boundaries: [Double]?
    var opening: Opening?

    private enum CodingKeys: String, CodingKey {
        case aspect, rows, boundaries
        case opening = "openingV2"
    }

    init(_ page: CGPDFPage, song: Song? = nil) {
        let size = page.visibleSize
        let ratio = size.height / size.width
        aspect = ratio
        if let song {
            let staves = song.lines.filter { $0.sourcePage == page.pageNumber }
            let starts = Set(staves.map { Double($0.y.lowerBound / (1000 * ratio)) }).sorted()
            rows = starts
            boundaries = Array(starts.dropFirst())
        } else {
            var links: [ClosedRange<Int>] = []
            let ink = Self.ink(page, size: size, links: &links)
            let height = Double(max(1, ink.count))
            rows = Self.separators(ink)
            boundaries = Self.lineBreaks(ink, links: links).map { Double($0) / height }
        }
    }

    static let width = 360

    /// Dark pixels in each pixel row of the page drawn `width` wide, top row first. Columns
    /// inked down the whole page, such as a frame or a scanner's shadow, don't count.
    static func ink(_ page: CGPDFPage, size: CGSize, links: inout [ClosedRange<Int>]) -> [Int] {
        let width = Self.width
        guard let (pixels, height) = page.gray(width: width, maxHeight: 1200) else { return [] }
        var rows = [Int](repeating: 0, count: height), columns = [Int](repeating: 0, count: width)
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < 235 {
                rows[y] += 1
                columns[x] += 1
            }
        }
        for x in 0..<width {
            if columns[x] * 10 > height * 9 {
                for y in 0..<height where pixels[y * width + x] < 235 { rows[y] -= 1 }
                continue
            }
            var start: Int?
            for y in 0...height {
                if y < height && pixels[y * width + x] < 235 { start = start ?? y }
                else if let top = start {
                    if y - top >= width / 20 { links.append(top...(y - 1)) }
                    start = nil
                }
            }
        }
        return rows
    }

    private static func separators(_ ink: [Int]) -> [Double] {
        // Separate dense staff bands at the widest paper gap between them. A
        // short footer or page number can't start a new system on its own.
        var bands: [Int] = []
        var previous = -100, gap = 0, widest = 0, middle = 0
        for (y, count) in ink.enumerated() {
            gap = count < 5 ? gap + 1 : 0
            if gap > widest { widest = gap; middle = y - gap / 2 }
            if count > Self.width / 2 {
                if y - previous > 26 { bands.append(bands.isEmpty ? 0 : (widest > 1 ? middle : (previous + y) / 2)) }
                previous = y
                widest = 0
            }
        }
        return bands.map { Double($0) / Double(ink.count) }
    }

    /// At thumbnail size a beam or a line of fingering can touch the staff
    /// band. Look for evenly spaced rules inside that band.
    private static func regularStaff(_ band: [ClosedRange<Int>]) -> ClosedRange<Int>? {
        guard (4...7).contains(band.count) else { return nil }
        let lengths = band.count == 4 ? [4] : [6, 5]
        for length in lengths where length <= band.count {
            for start in 0...(band.count - length) {
                let rules = band[start..<(start + length)]
                let spacing = zip(rules, rules.dropFirst()).map {
                    Double($0.1.lowerBound + $0.1.upperBound - $0.0.lowerBound - $0.0.upperBound) / 2
                }
                if let low = spacing.min(), let high = spacing.max(),
                   high - low <= 1.5, rules.allSatisfy({ Double($0.count) <= low }) {
                    return band[start].lowerBound...band[start + length - 1].upperBound
                }
            }
        }
        return nil
    }

    private static func lineBreaks(_ ink: [Int], links: [ClosedRange<Int>]) -> [Int] {
        guard let first = ink.firstIndex(where: { $0 > 0 }), let last = ink.lastIndex(where: { $0 > 0 }) else { return [] }
        var blank: [Range<Int>] = []
        var open: Int?
        for y in first...last {
            if ink[y] == 0 { open = open ?? y }
            else if let start = open { blank.append(start..<y); open = nil }
        }
        // Three or more full-width rules close together are a staff or a TAB.
        var staves: [ClosedRange<Int>] = []
        var regular = Set<ClosedRange<Int>>()
        var rules: [ClosedRange<Int>] = []
        func close() {
            if let staff = regularStaff(rules) {
                // Four even lines can be bass TAB or unrelated markings.
                // Trust them for tight cuts only when a barline joins them
                // to the staff directly above.
                if rules.count > 4 || staves.last.map({ regular.contains($0) && linked($0, staff) }) == true {
                    regular.insert(staff)
                }
                staves.append(staff)
            } else if rules.count >= 3, let top = rules.first, let bottom = rules.last {
                staves.append(top.lowerBound...bottom.upperBound)
            }
            rules = []
        }
        for y in first...last where ink[y] > width / 2 {
            if let rule = rules.last, y == rule.upperBound + 1 {
                rules[rules.count - 1] = rule.lowerBound...y
                continue
            }
            if let rule = rules.last, y - rule.upperBound > 6 { close() }
            rules.append(y...y)
        }
        close()
        func between(_ upper: ClosedRange<Int>, _ lower: ClosedRange<Int>) -> [Range<Int>] {
            blank.filter { $0.lowerBound > upper.upperBound && $0.upperBound <= lower.lowerBound }
        }
        func linked(_ upper: ClosedRange<Int>, _ lower: ClosedRange<Int>) -> Bool {
            // A beam can extend a regular staff band beyond the barline by
            // one or two thumbnail pixels. Still require a continuous stroke
            // across the gap and almost the full height of both staves.
            let margin = regular.contains(upper) && regular.contains(lower)
                ? min(2, min(upper.count, lower.count) / 6) : 0
            return links.contains { $0.lowerBound <= upper.lowerBound + margin && $0.upperBound >= lower.upperBound - margin }
        }
        func separate(_ upper: ClosedRange<Int>, _ lower: ClosedRange<Int>) -> Bool {
            // Compare distances between pixels on both sides. Subtracting
            // another pixel from the gap discards close but distinct systems.
            (lower.lowerBound - upper.upperBound) * 4 >= (max(upper.count, lower.count) - 1) * 5
                && !linked(upper, lower)
        }
        func continuesSoloRun(_ music: [ClosedRange<Int>], _ tail: ClosedRange<Int>) -> Bool {
            guard music.count >= 3, music.allSatisfy({ regular.contains($0) }),
                  let last = music.last, separate(last, tail) else { return false }
            let steps = zip(music, music.dropFirst()).map { $1.lowerBound - $0.lowerBound }.sorted()
            let usual = steps[steps.count / 2]
            let step = tail.lowerBound - last.lowerBound
            // A beam may cover the final staff's outer rules. Unlike distant
            // credits, the band still follows the page's rhythm and scale.
            return step * 4 >= usual * 3 && step * 4 <= usual * 5
                && min(last.count, tail.count) * 3 >= max(last.count, tail.count) * 2
        }
        func confirmedSystems(_ music: [ClosedRange<Int>]) -> Bool {
            let known = music.count { regular.contains($0) }
            guard known >= 3, known >= music.count - 1,
                  let first = music.first, let last = music.last else { return false }
            let adjacent = zip(music, music.dropFirst())
            if regular.contains(first), regular.contains(last) || continuesSoloRun(Array(music.dropLast()), last),
               adjacent.allSatisfy({ separate($0.0, $0.1) }) { return true }
            // Repeated joined pairs are strong evidence of piano or score/TAB
            // systems even if notes obscure one staff in the thumbnail.
            return music.count.isMultiple(of: 2) && adjacent.enumerated().allSatisfy { index, pair in
                linked(pair.0, pair.1) == index.isMultiple(of: 2)
            }
        }
        // Dense footer lettering can look like another staff. Its much larger
        // gap must not set the minimum distance between confirmed systems.
        var shortLastPage = false
        if staves.count >= 3, let last = staves.last, !regular.contains(last) {
            let music = Array(staves.dropLast())
            let previous = staves[staves.count - 2]
            // Short final pages can have just two systems. Only discount a
            // distant, irregular footer when both staves are clear and unlinked.
            let shortPage = music.count == 2 && music.allSatisfy { regular.contains($0) }
                && separate(music[0], previous) && last.lowerBound * 5 >= ink.count * 4
                && last.lowerBound - previous.upperBound >= 3 * (previous.lowerBound - music[0].lowerBound)
            if (shortPage || confirmedSystems(music)), !linked(previous, last),
               !continuesSoloRun(music, last) {
                shortLastPage = shortPage
                staves.removeLast()
            }
        }
        let pairs = Array(zip(staves, staves.dropFirst()))
        let confirmed = shortLastPage || confirmedSystems(staves)
        // Staves of one system rarely have blank paper between them; systems do. When a
        // spacious layout leaves some inside systems too, only the taller cluster cuts.
        let widest = pairs.map { between($0.0, $0.1).max { $0.count < $1.count } }
        let heights = widest.compactMap { $0?.count }.sorted()
        var floor = 1
        for (low, high) in zip(heights, heights.dropFirst()) where high - low >= 5 && high * 5 >= low * 9 { floor = high }
        var cuts = Set<Range<Int>>()
        for (pair, band) in zip(pairs, widest) {
            guard let band, confirmed || band.count >= floor else { continue }
            cuts.insert(band)
            for other in between(pair.0, pair.1) where !confirmed && other.count >= max(6, min(18, band.count * 4 / 5)) {
                cuts.insert(other)
            }
        }
        let top = staves.first?.lowerBound ?? last
        let bottom = staves.last?.upperBound ?? first
        // Keep title and footer pixels in the outer cards of a confirmed run.
        for gap in blank where !confirmed && gap.count >= 12 && (gap.upperBound <= top || gap.lowerBound > bottom) {
            cuts.insert(gap)
        }
        var boundaries = cuts.map { ($0.lowerBound + $0.upperBound) / 2 }
        // Several stems can occupy up to 5% of a scanline on tightly set
        // solo pages. Require a whole run of separate, regular staves before
        // allowing this many pixels; keep paired staves and dense gaps intact.
        let solo = confirmed && staves.count >= 3 && regular.count == staves.count
            && pairs.allSatisfy { separate($0.0, $0.1) }
        let inkLimit = width / (solo ? 20 : (confirmed ? 25 : 40))
        for (upper, lower) in pairs {
            let gap = (upper.upperBound + 1)..<lower.lowerBound
            guard between(upper, lower).isEmpty, !linked(upper, lower) else { continue }
            if !confirmed {
                let wide = gap.count >= 2 * max(upper.count, lower.count)
                guard regular.count >= 3 || wide, regular.contains(upper), regular.contains(lower),
                      separate(upper, lower) else { continue }
            }
            // A sparse local trough between separate regular staves can retain a
            // few fingering/stem pixels even when no entire raster row is white.
            let middle = (gap.lowerBound + gap.upperBound) / 2
            if let trough = gap.min(by: {
                ink[$0] == ink[$1] ? abs($0 - middle) < abs($1 - middle) : ink[$0] < ink[$1]
            }), ink[trough] <= inkLimit {
                boundaries.append(trough)
            }
        }
        return boundaries.sorted()
    }
}

enum PDFLayout {
    static func suggestedRows(_ slices: [ScoreSlice], paper: [PageGeometry]) -> [ScoreSlice] {
        slices.flatMap { suggestedRows($0, paper: paper, scan: nil) }
    }

    static func suggestedRows(_ slice: ScoreSlice, paper: [PageGeometry], scan: PageScan?) -> [ScoreSlice] {
        guard slice.stack == nil, paper.indices.contains(slice.page - 1) else { return [slice] }
        let info = paper[slice.page - 1]
        let proposed = info.boundaries ?? info.rows
        let cuts = (scan?.systemBreaks(proposed) ?? proposed).filter { $0 > slice.top && $0 < slice.bottom }
        let edges = [slice.top] + cuts + [slice.bottom]
        return zip(edges, edges.dropFirst()).map { top, bottom in
            ScoreSlice(id: top == slice.top ? slice.id : UUID(), page: slice.page, top: top, bottom: bottom)
        }
    }

    /// Printed rows in playing order: a repeat is written out as copies of its rows, and
    /// rows the player sits out are marked.
    static func played(_ rows: [ScoreSlice], signs: [RowSigns], joinMargins: Bool = false) -> [ScoreSlice] {
        // On a fresh import, a short heading or page number can occupy a slice of its own.
        // Keep its ink with the adjoining music, without allocating it a turn or a duration.
        // Retain printed indices until after repeat and D.C. resolution.
        var music = rows
        var attached = Set<Int>()
        if joinMargins {
            for index in rows.indices where signs[index].isPageMargin && rows[index].stack == nil {
                let edge = rows[index]
                let header = edge.top == 0
                let footer = edge.bottom == 1
                let neighbor = header ? index + 1 : index - 1
                // A margin only exists on a page with music. Its first non-margin
                // neighbor is that music, even if the closing bar was unreadable.
                guard header || footer, rows.indices.contains(neighbor),
                      rows[neighbor].page == edge.page, rows[neighbor].stack == nil,
                      !signs[neighbor].isPageMargin else { continue }
                // On a short, single-system page a small heading may occupy over a
                // quarter of the PDF. Compare it with the adjoining music as well.
                let height = edge.bottom - edge.top
                let musicHeight = rows[neighbor].bottom - rows[neighbor].top
                let singleSystemHeading = header && rows[neighbor].bottom == 1 && height < musicHeight
                // A short PDF page may have *both* a heading and a page number.
                // Only relax the height rule for an intact system between two
                // smaller, staff-free margins. Keep all ink in the music slice.
                let other = header ? neighbor + 1 : neighbor - 1
                let framedSystem = height < musicHeight && signs[neighbor].hasCompleteSystem &&
                    rows.indices.contains(other) && rows[other].page == edge.page && rows[other].stack == nil &&
                    signs[other].isPageMargin && rows[other].bottom - rows[other].top < musicHeight &&
                    (header ? rows[other].bottom == 1 && rows[other].top == rows[neighbor].bottom
                            : rows[other].top == 0 && rows[other].bottom == rows[neighbor].top)
                guard height <= 0.25 || height <= musicHeight / 2 || singleSystemHeading || framedSystem else { continue }
                if header, edge.bottom == rows[neighbor].top { music[neighbor].top = 0 }
                else if footer, edge.top == rows[neighbor].bottom { music[neighbor].bottom = 1 }
                else { continue }
                attached.insert(index)
            }
        }
        var visited = Set<Int>()
        return RepeatOrder.rows(signs).compactMap { index in
            guard !attached.contains(index) else { return nil }
            var row = visited.insert(index).inserted ? music[index] : music[index].duplicate()
            row.rests = signs[index].rests ? true : nil
            row.estimatedMeasures = signs[index].estimatedMeasures
            return row
        }
    }

    /// Flowing paper spends time on all it passes. Shorten wide blank bands inside a row, such as
    /// the foot of a page, and keep everything printed. Widths are in 976-wide units, like row gaps.
    static func closedUp(_ rows: [MusicPage], document: CGPDFDocument, wider limit: Int = 40, margin: Int = 12) -> [MusicPage] {
        func pixels(_ units: Int) -> Int { units * PageGeometry.width / 976 }
        var scans: [Int: [Int]] = [:]
        func ink(_ index: Int) -> [Int] {
            if let known = scans[index] { return known }
            var links: [ClosedRange<Int>] = []
            let scan = document.page(at: index).map { PageGeometry.ink($0, size: $0.visibleSize, links: &links) } ?? []
            scans[index] = scan
            return scan
        }
        func close(_ part: ScoreRegion) -> [ScoreRegion] {
            let ink = ink(part.page), height = Double(ink.count)
            let first = Int((part.top * height).rounded(.up)), last = Int(part.bottom * height)
            guard first < last, last <= ink.count, ink[first..<last].contains(where: { $0 > 0 }) else { return [part] }
            var kept: [ScoreRegion] = []
            var top = part.top
            func keep(to bottom: Double) {
                guard bottom > top else { return }
                var piece = part
                piece.top = top
                piece.bottom = bottom
                kept.append(piece)
            }
            var y = first
            while y < last {
                guard ink[y] == 0 else { y += 1; continue }
                let start = y
                while y < last, ink[y] == 0 { y += 1 }
                guard y - start > pixels(limit) else { continue }
                if start > first { keep(to: Double(start + pixels(margin)) / height) }
                top = y < last ? Double(y - pixels(margin)) / height : part.bottom
            }
            keep(to: part.bottom)
            return kept
        }
        return rows.map { row in
            var row = row
            row.regions = row.regions.flatMap(close)
            return row
        }
    }

    static func pages(_ score: SavedScore, document: CGPDFDocument, overlap: Bool,
                      hideTitle: Bool = false) -> [MusicPage] {
        var legacy: [Int: PageGeometry] = [:]
        func geometry(_ index: Int) -> PageGeometry? {
            if let paper = score.paper, paper.indices.contains(index - 1) { return paper[index - 1] }
            if let cached = legacy[index] { return cached }
            guard let page = document.page(at: index) else { return nil }
            let result = PageGeometry(page)
            legacy[index] = result
            return result
        }
        var carry: ScoreRegion?
        return score.slices.enumerated().map { index, slice in
            var page = MusicPage(slice: slice, index: index)
            let parts = slice.regions.compactMap { part -> ScoreRegion? in
                guard let info = geometry(part.page) else { return nil }
                var region = ScoreRegion(page: part.page, top: part.top, bottom: part.bottom, aspect: info.aspect)
                if hideTitle, part.page == 1, slice.stack == nil, part.top == 0,
                   let opening = info.opening, opening.top > 0, opening.top < opening.staffBottom,
                   opening.staffBottom <= part.bottom {
                    region.top = opening.top
                }
                return region
            }
            if let carry, let first = parts.first,
               first.page != carry.page || first.top > carry.top || first.bottom < carry.bottom {
                page.regions.append(carry)
            }
            page.regions += parts
            if overlap, var last = parts.last, let info = geometry(last.page) {
                let start = info.rows.last { $0 < last.bottom - 0.006 } ?? 0
                // For a scan without visible staff lines, retain a bottom strip.
                let fallback = max(0, last.bottom - 0.25 / last.aspect)
                last.top = max(last.top, info.rows.isEmpty ? fallback : start)
                carry = last
            }
            return page
        }
    }
}
