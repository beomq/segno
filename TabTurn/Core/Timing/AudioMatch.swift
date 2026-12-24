import Foundation

enum AudioMatchError: String, Error, LocalizedError, Codable {
    case bars, meter, uncertain, tooLong, unreadable

    var errorDescription: String? {
        switch self {
        case .bars: localized("Some bar counts are missing. Check the line breaks or time the first line yourself.")
        case .meter: localized("The time signature changes or isn’t supported. Tap Mark as you play to save each turn.")
        case .uncertain: localized("The beat and the score don’t line up. Check that the versions match or time the first line yourself.")
        case .tooLong: localized("For tracks over 20 minutes, mark turns manually.")
        case .unreadable: localized("Couldn’t detect a beat in this file. Mark turns as you listen.")
        }
    }
}

/// Relative media positions for each visit, including the end. The first note's
/// absolute time stays in AutomaticTiming.start so a lead-in can be edited independently.
struct AudioMatch: Codable, Equatable, Sendable {
    let offsets: [Double]
    let bpm: Int
    var beatsPerMeasure: Int?

    func fits(_ rowCount: Int) -> Bool {
        offsets.count == rowCount + 1 && offsets.first == 0 && (30...240).contains(bpm) &&
        beatsPerMeasure.map { (2...4).contains($0) } != false &&
        offsets.allSatisfy { $0.isFinite && (0...1210).contains($0) } &&
        zip(offsets, offsets.dropFirst()).allSatisfy { $1 > $0 }
    }
}
