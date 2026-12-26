import Foundation

/// An opt-in prediction rule. The two taps are media timestamps, even at half speed.
/// Keep the original scan weights so a later rescan cannot silently retime a performance.
struct AutomaticTiming: Codable, Equatable {
    static let minimumLineDuration = 0.5

    enum Basis: Codable, Equatable {
        case printed
        case firstLine(end: Double)
        case recordedTurns
        case audio(AudioMatch)
        case custom(PrintedTempo)
    }

    fileprivate(set) var basis: Basis
    fileprivate(set) var start: Double
    let measures: [Int]?
    let tempo: PrintedTempo?

    var firstEnd: Double? {
        if case .firstLine(let end) = basis { return end }
        return nil
    }

    init(_ basis: Basis, start: Double, score: SavedScore) {
        self.basis = basis
        self.start = start
        measures = Self.measures(in: score)
        tempo = basis == .printed && score.arrangement == nil ? score.printedTempo : nil
    }

    static func measures(in score: SavedScore) -> [Int]? {
        guard score.arrangement == nil else { return nil }
        let rows = score.rowSlices ?? score.slices
        let counts = rows.compactMap(\.estimatedMeasures)
        return counts.count == rows.count && counts.allSatisfy { (1...32).contains($0) } ? counts : nil
    }

    func valid(for timing: RowTiming) -> Bool {
        guard timing.order.count > 1, start.isFinite, start >= 0, start < 1_000_000_000,
              timing.times.values.allSatisfy({ $0 > start }) else { return false }
        if let measures {
            guard measures.count == timing.order.count, measures.allSatisfy({ (1...32).contains($0) }),
                  timing.song == nil else { return false }
        }
        if let tempo, basis != .printed || measures == nil || !tempo.isValid { return false }
        switch basis {
        case .audio(let match):
            return (timing.song != nil || measures != nil) && match.fits(timing.order.count)
        case .custom(let value):
            return value.isValid && (timing.song != nil || measures != nil)
        case .printed:
            return timing.song != nil || tempo != nil
        case .firstLine(let end):
            let effectiveEnd = timing.times[1] ?? end
            return end.isFinite && end < 1_000_000_000 && end - start >= Self.minimumLineDuration &&
                effectiveEnd - start >= Self.minimumLineDuration &&
                timing.times.allSatisfy { $0.key == 1 || $0.value > effectiveEnd }
        case .recordedTurns:
            return !timing.times.isEmpty
        }
    }
}

/// Only measured entries are stored. A repeated line has a separate visit each time.
struct RowTiming: Codable, Equatable {
    enum Visit: Codable, Equatable {
        case arranged(Song, Int)
        case slice(Int, ScoreSlice)
    }

    private(set) var order: [Visit]
    /// Capture scan weights when the first timestamp is saved. They are never part
    /// of a visit's identity, and a later rescan must not move an existing recording.
    let measuredBars: [Int]?
    private(set) var times: [Int: Double] = [:]
    /// Media duration is only an anchor while using that particular reference.
    private(set) var endTime: Double?
    /// A completed multi-line screen can contain untapped lines. A partial take
    /// must never gain those extra turns just because its length can be estimated.
    private(set) var tailOnLastScreen: Bool?

    var withoutReferenceEnd: Self {
        guard endTime != nil else { return self }
        var result = self
        result.endTime = nil
        if let last = times.keys.max(), last + 1 < order.count { result.tailOnLastScreen = true }
        return result
    }
    private(set) var guide: AutomaticTiming?
    // Preserve the pre-v10 machine-generated guide, without using it to turn.
    private(set) var previousGuide: AutomaticTiming?
    /// An explicit intro is a measured cue. Preserve it even when predictions are off.
    private(set) var recordedStart: Double?
    var start: Double { guide?.start ?? recordedStart ?? 0 }

    var song: Song? {
        guard case .arranged(let song, _) = order.first, order.count == song.lines.count else { return nil }
        return song
    }

    init(score: SavedScore) {
        measuredBars = AutomaticTiming.measures(in: score)
        if let song = score.arrangement {
            order = song.lines.indices.map { .arranged(song, $0) }
        } else {
            order = (score.rowSlices ?? score.slices).enumerated().map { index, row in
                // Scan metadata is not the identity of a visit.
                var plain = row
                plain.rests = nil
                plain.estimatedMeasures = nil
                return .slice(index, plain)
            }
        }
    }

    /// A tab file knows when each bar begins. These are its times, not marks to be edited or saved.
    init(score: SavedScore, clock: TabClock) {
        self.init(score: score)
        // A recording may begin in the middle of the piece. The bars before it have no time on it.
        let start = max(0, clock.starts[0])
        for visit in order.indices.dropFirst() where clock.starts[visit] > start { times[visit] = clock.starts[visit] }
        if start > 0 { recordedStart = start }
        if order.count > 1 { endTime = clock.end }
    }

    private enum CodingKeys: String, CodingKey { case order, times, endTime, tailOnLastScreen, guide, measuredBars, previousGuide, recordedStart }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        order = try values.decode([Visit].self, forKey: .order)
        measuredBars = try values.decodeIfPresent([Int].self, forKey: .measuredBars)
        times = try values.decode([Int: Double].self, forKey: .times)
        endTime = try values.decodeIfPresent(Double.self, forKey: .endTime)
        tailOnLastScreen = try values.decodeIfPresent(Bool.self, forKey: .tailOnLastScreen)
        guide = try values.decodeIfPresent(AutomaticTiming.self, forKey: .guide)
        previousGuide = try values.decodeIfPresent(AutomaticTiming.self, forKey: .previousGuide)
        recordedStart = try values.decodeIfPresent(Double.self, forKey: .recordedStart)
        try validate()
    }

    /// Visits are rebuilt from one copy of the playing order. In particular, never
    /// serialize Song.rawValue (a title) or an old audio analysis into an iCloud value.
    struct Marks: Codable, Sendable {
        let count: Int
        let times: [Int: Double]
        let measuredBars: [Int]?
        let tailOnLastScreen: Bool?
        let recordedStart: Double?
        let firstLine: AutomaticTiming?

        init(_ source: RowTiming) {
            count = source.order.count
            times = source.times
            measuredBars = source.measuredBars
            tailOnLastScreen = source.withoutReferenceEnd.tailOnLastScreen
            recordedStart = source.recordedStart
            firstLine = source.guide?.firstEnd == nil ? nil : source.guide
        }
    }

    init(marks: Marks, score: SavedScore) throws {
        order = RowTiming(score: score).order
        guard marks.count == order.count,
              marks.firstLine == nil || marks.firstLine?.firstEnd != nil,
              !marks.times.isEmpty || marks.firstLine != nil else { throw TurnSyncError.invalid }
        times = marks.times
        measuredBars = marks.measuredBars
        tailOnLastScreen = marks.tailOnLastScreen
        recordedStart = marks.recordedStart
        guide = marks.firstLine
        try validate()
    }

    private func validate() throws {
        func invalid(_ key: CodingKeys) -> DecodingError {
            .dataCorrupted(.init(codingPath: [key], debugDescription: "Invalid timing: \(key.rawValue)"))
        }
        if let measuredBars, measuredBars.count != order.count || !measuredBars.allSatisfy({ (1...32).contains($0) }) {
            throw invalid(.measuredBars)
        }
        if let recordedStart, !recordedStart.isFinite || recordedStart < 0 || times.isEmpty || guide != nil {
            throw invalid(.recordedStart)
        }
        var previous = recordedStart ?? 0
        for visit in times.keys.sorted() {
            let time = times[visit]!
            guard order.indices.contains(visit), visit > 0, time.isFinite, time > previous,
                  time < 1_000_000_000 else { throw invalid(.times) }
            previous = time
        }
        if let endTime, times.isEmpty || !endTime.isFinite || endTime <= previous || endTime >= 1_000_000_000 {
            throw invalid(.endTime)
        }
        // Switching to first-line timing moves the tap for line two into the guide.
        if tailOnLastScreen == true && times.isEmpty && guide?.firstEnd == nil { throw invalid(.tailOnLastScreen) }
        if let guide, !guide.valid(for: self) { throw invalid(.guide) }
    }

    func matches(_ score: SavedScore) -> Bool { order == RowTiming(score: score).order }

    func aligned(to score: SavedScore) throws -> Self {
        let local = RowTiming(score: score).order
        guard local.count == order.count else { throw TurnSyncError.inconsistent }
        for (lhs, rhs) in zip(order, local) {
            switch (lhs, rhs) {
            case (.slice(let i, let a), .slice(let j, let b)) where i == j && a.sameRegion(as: b): continue
            case (.arranged, .arranged) where lhs == rhs: continue
            default: throw TurnSyncError.inconsistent
            }
        }
        var result = self
        result.order = local
        return result
    }

    func time(for visit: Int) -> Double? {
        guard order.indices.contains(visit) else { return nil }
        return visit == 0 ? 0 : times[visit] ?? (visit == 1 ? guide?.firstEnd : nil)
    }

    func visit(at seconds: Double) -> Int {
        var visit = time(for: 1).map { $0 <= seconds ? 1 : 0 } ?? 0
        for (index, time) in times where time <= seconds {
            visit = max(visit, index)
        }
        return visit
    }

    mutating func enable(_ basis: AutomaticTiming.Basis, from start: Double, score: SavedScore) throws {
        guard matches(score) else { throw BackingError.stale }
        let candidate = AutomaticTiming(basis, start: start, score: score)
        guard candidate.valid(for: self) else { throw BackingError.outOfOrder }
        guide = candidate
        recordedStart = nil
    }

    mutating func disableAutomatic() { guide = nil }

    mutating func stopPredicting() {
        if let end = guide?.firstEnd {
            // This timestamp actually came from the musician. Keep it when changing modes.
            if times[1] == nil { times[1] = end }
            recordedStart = start > 0 ? start : nil
        } else if let guide {
            previousGuide = guide
        }
        guide = nil
    }

    mutating func setFirstLine(start: Double, end: Double, score: SavedScore) throws {
        var draft = self
        draft.times[1] = nil
        try draft.enable(.firstLine(end: end), from: start, score: score)
        self = draft
    }

    /// Shift the intro without recomputing the original scan or changing a hand-entered mark.
    mutating func moveStart(to seconds: Double) throws {
        guard var guide, guide.basis != .recordedTurns else { throw BackingError.outOfOrder }
        if let end = guide.firstEnd { guide.basis = .firstLine(end: seconds + (end - guide.start)) }
        guide.start = seconds
        guard guide.valid(for: self) else { throw BackingError.outOfOrder }
        self.guide = guide
    }

    mutating func mark(visit: Int, at seconds: Double, endingAt duration: Double? = nil,
                       enteringLastScreen: Bool = false) throws {
        let rounded = (seconds * 10).rounded() / 10
        if visit == 1, let guide, guide.firstEnd != nil,
           rounded - guide.start < AutomaticTiming.minimumLineDuration { throw BackingError.outOfOrder }
        let earliest = visit > 1 ? time(for: 1) : nil
        let before = max(times.filter { $0.key < visit }.values.max() ?? 0, earliest ?? start)
        let after = times.filter { $0.key > visit }.values.min() ?? endTime ?? .infinity
        guard order.indices.contains(visit), visit > 0, seconds.isFinite, seconds < 1_000_000_000,
              rounded > before, rounded < after else { throw BackingError.outOfOrder }
        times[visit] = rounded
        if enteringLastScreen && visit + 1 < order.count { tailOnLastScreen = true }
        if let duration, duration.isFinite, duration > (times.values.max() ?? 0), duration < 1_000_000_000 {
            endTime = duration
        }
    }

    mutating func removeLast() {
        if let visit = times.keys.max() { times.removeValue(forKey: visit) }
        endTime = nil
        tailOnLastScreen = nil
        if times.isEmpty { recordedStart = nil }
        if times.isEmpty, guide?.basis == .recordedTurns { guide = nil }
    }

    mutating func reset() {
        times.removeAll()
        endTime = nil
        tailOnLastScreen = nil
        guide = nil
        previousGuide = nil
        recordedStart = nil
    }
}

/// Derived once per edit. A different viewport just selects different visits from this clock.
struct PlaybackTimeline {
    private let starts: [Double]
    /// Includes the estimated score end. Only "starts" can cause playback to turn.
    private var preview: [Double] = []
    private(set) var estimatedEnd: Double?

    func forecast(for visit: Int) -> Double? {
        preview.indices.contains(visit) ? preview[visit] : nil
    }

    /// Every bar of a tab has its own time.
    init(_ clock: TabClock) {
        starts = Array(clock.starts.dropLast())
        preview = clock.starts
        estimatedEnd = clock.end
    }

    init(_ timing: RowTiming? = nil) {
        guard let timing, !timing.times.isEmpty || timing.guide != nil else { starts = [0]; return }
        // The units are beats, estimated measures, or equal rows. Never mix them in one track.
        let positions: [Double]
        if case .audio(let match) = timing.guide?.basis {
            // Calibrated media seconds retain tempo variation, even between two corrections.
            positions = match.offsets
        } else if let song = timing.song {
            let beats = BeatMap(song: song)
            positions = (beats.starts + [beats.end]).map(Double.init)
        } else if let measures = timing.guide?.measures ?? timing.measuredBars {
            var totals = [0]
            for count in measures { totals.append(totals[totals.count - 1] + count) }
            positions = totals.map(Double.init)
        } else {
            positions = (0...timing.order.count).map(Double.init)
        }
        var anchors = timing.times
        if let firstEnd = timing.time(for: 1) { anchors[1] = firstEnd }
        let lastMark = anchors.keys.max() ?? 0
        if let end = timing.endTime { anchors[timing.order.count] = end }
        let start = timing.start
        var resolved = [start]
        var previous = 0
        let ordered = anchors.keys.sorted()
        for visit in ordered {
            let from = resolved[previous]
            let to = anchors[visit]!
            let span = positions[visit] - positions[previous]
            for index in (previous + 1)..<visit {
                let fraction = (positions[index] - positions[previous]) / span
                resolved.append(from + (to - from) * fraction)
            }
            if visit < timing.order.count { resolved.append(to) }
            previous = visit
        }
        // A song's outro is not an extra row. Estimate its score end independently of
        // the media duration. Interpolated screen boundaries remain authoritative.
        let count = timing.order.count
        let unit: Double?
        switch timing.guide?.basis {
        case .audio: unit = 1
        case .custom(let tempo): unit = timing.song != nil ? 60 / Double(tempo.bpm) : tempo.secondsPerMeasure
        case .printed:
            unit = timing.song.map { 60 / Double($0.printedBPM) } ?? timing.guide?.tempo?.secondsPerMeasure
        case .firstLine: unit = (resolved[1] - start) / positions[1]
        case .recordedTurns, nil:
            let first = timing.guide?.basis == .recordedTurns && lastMark > (ordered.first ?? 0) ? ordered[0] : 0
            unit = lastMark > first ? (resolved[lastMark] - resolved[first]) / (positions[lastMark] - positions[first]) : nil
        }
        if let unit, unit.isFinite, unit > 0, resolved.count <= count {
            let projected = resolved[lastMark] + (positions[count] - positions[lastMark]) * unit
            if projected.isFinite && projected < 1_000_000_000 {
                estimatedEnd = projected
                preview = resolved
                for index in resolved.count...count {
                    let next = resolved[lastMark] + (positions[index] - positions[lastMark]) * unit
                    preview.append(index == count ? timing.endTime ?? next : next)
                }
                // The last recorded screen may be split into smaller pages on
                // another device. Infer only its interior, never a partial take's tail.
                if timing.guide != nil || timing.tailOnLastScreen == true {
                    resolved = Array(preview.dropLast())
                }
            }
        }
        resolved[0] = 0 // The first page remains visible throughout a count-in or a spoken intro.
        starts = resolved
    }

    func time(for visit: Int) -> Double? {
        starts.indices.contains(visit) ? starts[visit] : nil
    }

    func visit(at seconds: Double) -> Int {
        var lower = 0, upper = starts.count
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if starts[middle] <= seconds { lower = middle }
            else { upper = middle }
        }
        return lower
    }
}
