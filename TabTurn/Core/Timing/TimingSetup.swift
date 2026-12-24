import Foundation

/// Edits a draft only. Saving the draft is the one place that changes the active player.
/// A score owns its marks. A recording method change never swaps the selected media.
struct TimingSetup {
    let score: SavedScore
    let duration: Double

    /// A mode change never erases marks. If line two was already tapped, that
    /// time also supplies the end of line one without asking for a second take.
    func choose(_ method: RecordingMethod, for track: inout BackingTrack) throws {
        guard !track.usesLegacyTiming, track.matches(score) else { throw BackingError.stale }
        var timing = track.rowTiming
        if method != .firstLine || timing?.guide?.firstEnd == nil { timing?.stopPredicting() }
        if method == .firstLine, timing?.guide == nil, let end = timing?.time(for: 1) {
            let start = timing?.start ?? 0
            try timing?.setFirstLine(start: start, end: end, score: score)
        }
        track.method = method
        track.rowTiming = timing
    }

    func moveStart(_ start: Double, in track: inout BackingTrack) throws {
        guard !track.usesLegacyTiming, track.matches(score), var timing = track.rowTiming else { throw BackingError.stale }
        try timing.moveStart(to: start)
        try validate(timing)
        track.rowTiming = timing
    }

    func validate(_ timing: RowTiming) throws {
        if duration > 0 {
            guard let firstChange = PlaybackTimeline(timing).time(for: 1), firstChange < duration
            else { throw BackingError.tooLate }
        }
    }
}
