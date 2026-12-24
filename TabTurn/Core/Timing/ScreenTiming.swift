import Foundation

/// Timings are in media seconds. A slow playback rate changes how quickly
/// the player moves through them, not the saved values.
struct ScreenTiming: Equatable {
    let start: Double
    let end: Double
    let estimated: Bool
    let waitingForTap: Bool
    let scoreEnd: Double
    let secondsPerBar: Double?

    var duration: Double { end - start }
    func remaining(at mediaTime: Double, rate: Double = 1) -> Double {
        max(0, end - max(start, mediaTime)) / rate
    }
}

/// A scheduled turn in the current viewport, expressed in playback-clock seconds.
/// The fill is invariant under speed changes. The time a person has left is not.
struct TurnProgress: Equatable {
    let fraction: Double
    let secondsLeft: Double

    init?(start: Double, end: Double, now: Double, rate: Double) {
        guard start.isFinite, end.isFinite, now.isFinite, rate.isFinite,
              rate > 0, start >= 0, start <= now, now < end else { return nil }
        fraction = (now - start) / (end - start)
        secondsLeft = (end - now) / rate
    }
}
