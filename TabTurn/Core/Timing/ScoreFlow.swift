import Foundation

/// Where flowing paper stands at a moment of the playback clock. It meets every row start
/// exactly, so rows of different height keep their time, not their speed. In between the pace
/// changes without a jolt. A repeat is another visit further down: the paper never runs back.
struct ScoreFlow: Equatable {
    private let starts: [Double]
    private let tops: [Double]
    /// Paper speed at each start. Zero at both ends: the first row waits, the last one stays.
    private let paces: [Double]

    /// `starts` may end before `tops` when the rest of the score has no times yet.
    init?(starts: [Double], tops: [Double]) {
        let count = min(starts.count, tops.count)
        let starts = Array(starts.prefix(count)), tops = Array(tops.prefix(count))
        guard count > 0, Self.rises(starts), Self.rises(tops) else { return nil }
        var paces = [Double](repeating: 0, count: count)
        for i in starts.indices.dropFirst().dropLast() {
            let before = starts[i] - starts[i - 1], after = starts[i + 1] - starts[i]
            let arriving = (tops[i] - tops[i - 1]) / before, leaving = (tops[i + 1] - tops[i]) / after
            // The weighted harmonic mean (Fritsch and Carlson) cannot overshoot a row.
            let first = 2 * after + before, second = after + 2 * before
            paces[i] = (first + second) / (first / arriving + second / leaving)
        }
        self.starts = starts
        self.tops = tops
        self.paces = paces
    }

    /// The clock asks this before it offers any starts, so a score that cannot flow turns its pages.
    static func rises(_ values: [Double]) -> Bool {
        values.allSatisfy(\.isFinite) && zip(values, values.dropFirst()).allSatisfy { $0 < $1 }
    }

    /// The row being played. Before the first start it is the first row, still waiting.
    func visit(at seconds: Double) -> Int {
        var low = 0, high = starts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if starts[middle] <= seconds { low = middle } else { high = middle }
        }
        return low
    }

    func position(at seconds: Double) -> Double {
        let row = visit(at: seconds)
        guard seconds > starts[row], row + 1 < starts.count else { return tops[row] }
        let length = starts[row + 1] - starts[row]
        let t = (seconds - starts[row]) / length
        let height = tops[row + 1] - tops[row]
        return tops[row] + height * t * t * (3 - 2 * t)
            + length * t * (1 - t) * (paces[row] * (1 - t) - paces[row + 1] * t)
    }
}

/// Frames come more often than clock samples, and a video reports its time unevenly.
/// Run on at the playing speed, settle small differences, and follow a real seek at once.
struct SteadyClock {
    private static let tolerance = 0.25
    private(set) var time = 0.0

    /// True when the clock was moved rather than played.
    mutating func advance(to target: Double, after elapsed: Double, rate: Double) -> Bool {
        let expected = time + elapsed * rate
        guard abs(target - expected) <= Self.tolerance else { time = target; return true }
        time = expected + (target - expected) * min(1, elapsed * 4)
        return false
    }

    mutating func rest(at target: Double) -> Bool {
        defer { time = target }
        return abs(target - time) > Self.tolerance
    }
}
