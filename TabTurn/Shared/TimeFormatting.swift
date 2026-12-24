import Foundation

extension Double {
    var shortClock: String {
        guard isFinite, self >= 0, self < 1_000_000_000 else { return "—" }
        let seconds = Int(rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    var compactSeconds: String { formatted(.number.precision(.fractionLength(0...1))) + localized("s") }

    var playbackTime: String {
        guard isFinite, self >= 0, self < 1_000_000_000 else { return "—" }
        let tenths = Int((self * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}
