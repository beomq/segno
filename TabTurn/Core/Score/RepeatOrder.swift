import Foundation

/// What a scan found in one row, left to right. `bar` is an ordinary barline, the one
/// that closes the row included; the line that opens a row is not listed. `ending` is
/// the left hook of a volta bracket.
struct RowSigns: Equatable, Sendable {
    enum Sign: Equatable, Sendable { case bar, start, end, both, ending }

    var signs: [Sign] = []
    var rests = false
    /// One return through the original printed rows. Without a coda, stop there.
    var returnPass: ClosedRange<Int>?
    var resumeAtCoda: Int?
    var mayPlayPartialLine = false
    var isPageMargin = false
    var hasCompleteSystem = false
    /// Attached to the first printed row of a complete scan, before expanding repeats.
    var openingTempo: PrintedTempo?
    var printedMeter: ScoreMeter?
    var opening: PageGeometry.Opening?

    /// Only count measure endings. The left repeat dots and a volta hook are not measures.
    /// A jump inside a line can mean that only part of the line is played on a repeat.
    var estimatedMeasures: Int? {
        guard hasCompleteSystem, !mayPlayPartialLine else { return nil }
        let bars = signs.filter { $0 != .ending }
        let endings = bars.first == .start ? bars.dropFirst() : bars[...]
        guard (1...32).contains(endings.count), !endings.contains(.start),
              endings.dropLast().allSatisfy({ $0 == .bar }) else { return nil }
        return endings.count
    }
}

enum RepeatOrder {
    /// Row indices in playing order. Every repeat is played twice. On the second pass the
    /// first bracket of the section sends the player past the closing sign, which is where
    /// the second ending begins. A row is the smallest unit: a sign in the middle of a row
    /// shows the whole row again.
    static func rows(_ rows: [RowSigns]) -> [Int] {
        var order: [Int] = []
        func play(_ row: Int) {
            if order.last != row { order.append(row) }
        }
        var open = 0
        var ending: (row: Int, opensRow: Bool)?
        // A bracket right after a closing sign is the second ending, not a new first one.
        var closed = false
        var skipUntil = 0
        var firstEndingOnly = IndexSet()
        for (row, found) in rows.enumerated() {
            guard row >= skipUntil else { continue }
            play(row)
            var played = false
            for (index, sign) in found.signs.enumerated() {
                switch sign {
                case .bar:
                    played = true
                    closed = false
                case .start:
                    open = row
                    ending = nil
                    closed = false
                case .ending:
                    if !closed, ending == nil { ending = (row, !played) }
                    closed = false
                case .end, .both:
                    let last = ending.map { $0.opensRow ? $0.row - 1 : $0.row } ?? row
                    if open <= last { (open...last).forEach(play) }
                    let closesRow = index == found.signs.count - 1
                    // Keep shared boundary lines. Only the lines entirely
                    // inside the first ending disappear on a D.S. return.
                    let resume = closesRow ? row + 1 : row
                    if ending != nil, last + 1 < resume {
                        firstEndingOnly.insert(integersIn: (last + 1)..<resume)
                    }
                    if !closesRow { play(row) }
                    open = resume
                    ending = nil
                    closed = sign == .end
                    played = true
                }
            }
            // After a jump, visit the printed rows once and stop at Fine.
            // Never feed the expanded order back into repeat processing.
            if let pass = found.returnPass, pass.lowerBound >= 0, pass.upperBound <= row {
                if let coda = found.resumeAtCoda {
                    guard pass.upperBound < row, coda >= row, rows.indices.contains(coda) else { continue }
                    guard !firstEndingOnly.contains(pass.lowerBound),
                          !firstEndingOnly.contains(pass.upperBound) else { continue }
                    for item in pass where !firstEndingOnly.contains(item) { play(item) }
                    // The coda can begin to the right of D.S. on the same system.
                    // Revisit that row without executing its instructions a second time.
                    if coda == row { play(row) }
                    skipUntil = coda
                    open = coda
                    ending = nil
                    closed = false
                    continue
                }
                pass.forEach(play)
                break
            }
        }
        return order
    }
}
