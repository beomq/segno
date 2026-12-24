import Foundation

/// The score owns one timeline. No video ID, link, audio path or media permission
/// is needed to read it. A deliberately empty timeline also prevents a cleared
/// take from reappearing when the old media index is read again.
struct ScoreTiming: Codable, Equatable, Sendable {
    static let localRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    let version: Int
    let revision: UUID
    private(set) var rows: RowTiming?
    let cues: [Double]
    let order: [UUID]
    let wide: Bool?
    let prefersLegacy: Bool?
    let method: RecordingMethod?
    let lead: Double
    let linked: Bool
    let practiceRate: Double
    /// Denormalized for the library. The reader always verifies the actual marks.
    let recorded: Bool

    // Version 11 files have no clock. Give each such take its own stable starting point.
    private let clock: TurnHistory?
    var history: TurnHistory { clock ?? TurnHistory().advanced(by: revision) }

    init(_ track: BackingTrack, rate: Double = 1, continuing previous: ScoreTiming? = nil,
         writer: UUID? = nil, merging other: ScoreTiming? = nil) {
        version = 1
        revision = UUID()
        var history = previous?.history ?? TurnHistory()
        if let other { history = history.merged(with: other.history) }
        clock = writer.map { history.advanced(by: $0) }
        rows = track.rowTiming?.withoutReferenceEnd
        cues = track.cues
        order = track.order
        wide = track.wide
        prefersLegacy = track.prefersLegacyTiming
        method = track.method
        lead = track.lead
        linked = track.linked
        practiceRate = rate
        recorded = track.hasRecordedTiming
    }

    init(restoring source: SharedTurns.Packet, rows: RowTiming?) {
        version = 1
        revision = source.revision
        clock = source.history
        self.rows = rows
        cues = []
        order = []
        wide = nil
        prefersLegacy = nil
        method = source.method
        lead = source.lead
        linked = source.linked
        practiceRate = source.practiceRate
        recorded = rows != nil
    }

    func aligned(to score: SavedScore) throws -> Self {
        var result = self
        result.rows = try rows?.aligned(to: score)
        return result
    }

    /// Build a transient view for a clock. Switching clocks never writes the timeline.
    func applying(to reference: BackingTrack) -> BackingTrack {
        var result = reference
        // Build 11 sometimes stored the length of the video after the last
        // tap. Reopening must not turn that duration into the score's length.
        result.rowTiming = rows?.withoutReferenceEnd
        result.cues = cues
        result.order = order
        result.wide = wide
        result.prefersLegacyTiming = prefersLegacy
        result.method = method
        result.lead = lead
        result.linked = linked
        return result
    }

    func standalone(for score: SavedScore) -> BackingTrack {
        applying(to: BackingTrack(id: score.id, name: score.title, source: .score))
    }

    /// Keep manual corrections and a measured first line. Old automatic beat
    /// matches may be recovered from the untouched reference, never run on open.
    static func imported(_ reference: BackingTrack, for score: SavedScore) -> Self? {
        guard reference.hasRecordedTiming, reference.matches(score) else { return nil }
        var copy = reference
        if copy.rowTiming?.guide?.firstEnd == nil { copy.rowTiming?.stopPredicting() }
        let result = Self(copy)
        return result.valid ? result : nil
    }

    var valid: Bool {
        version == 1 && (clock?.valid ?? true) && practiceRate.isFinite && (0.25...4).contains(practiceRate) &&
        lead.isFinite && cues.allSatisfy { $0.isFinite && $0 > 0 && $0 < 1_000_000_000 } &&
        zip(cues, cues.dropFirst()).allSatisfy { $0 < $1 }
    }
}

enum ScoreTimingError: LocalizedError {
    case unreadable, changed

    var errorDescription: String? {
        switch self {
        case .unreadable: localized("Couldn’t read the saved turn times. The existing file won’t be overwritten.")
        case .changed: localized("Timing changed in another window. Reopen the score to see the latest marks.")
        }
    }
}

/// Binary search over sorted first-new-row indices. Called on every clock sample.
extension Array where Element == Int {
    func pageContaining(_ visit: Int) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            if self[mid] <= visit { low = mid + 1 } else { high = mid }
        }
        return Swift.max(low - 1, 0)
    }
}
