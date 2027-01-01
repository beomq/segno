import Foundation

/// The user's intent is separate from the layout and from the saved timestamps.
/// Older tracks have no choice, but can still play the marks they already contain.
enum RecordingMethod: String, Codable {
    case screen, line, firstLine

    var title: String {
        switch self {
        case .screen: localized("Each screen")
        case .line: localized("Each line")
        case .firstLine: localized("First line")
        }
    }
}

struct BackingTrack: Codable, Identifiable, Equatable {
    enum Source: Codable, Equatable {
        case score // In memory only. Independent of all practice media.
        case youtube(String)
        case audio(String)
    }

    var id = UUID()
    var name: String
    let source: Source
    var cues = [Double]() // Entry times for pages 2 onward. Page 1 always starts at zero.
    var wide: Bool?
    var order = [UUID]()
    var lead = 0.0
    var linked = false
    // Optional keys keep old backings.json files decodable without migrating cues.
    var rowTiming: RowTiming?
    var prefersLegacyTiming: Bool?
    var mediaDuration: Double?
    var method: RecordingMethod?
    /// For a tab: the seconds of this recording at which bars begin, counted as they are played.
    var bars: [Int: Double]?
    /// The bars of the file in the order they were played when those marks were made.
    var barOrder: [Int]?

    /// The marks counted in another order. Each stays with its bar and with the time that bar comes round; one whose bar is gone goes too.
    func bars(in order: [Int]) -> [Int: Double]? {
        guard let bars else { return nil }
        func turns(_ order: [Int]) -> [[Int]] {
            var heard: [Int: Int] = [:]
            return order.map { bar in heard[bar, default: 0] += 1; return [bar, heard[bar]!] }
        }
        let before = turns(barOrder ?? order), places = Dictionary(zip(turns(order), order.indices)) { first, _ in first }
        let moved = bars.compactMap { place, time in before.indices.contains(place) ? places[before[place]].map { ($0, time) } : nil }
        return moved.isEmpty ? nil : Dictionary(moved) { first, _ in first }
    }
    var recordingMethod: RecordingMethod {
        if usesLegacyTiming { return .screen }
        return method ?? (rowTiming?.guide?.firstEnd != nil ? .firstLine : .screen)
    }
    var hasRecordedTiming: Bool {
        usesLegacyTiming || rowTiming?.times.isEmpty == false || rowTiming?.guide?.firstEnd != nil
    }

    // Metadata from earlier imports still round-trips. New files are never analyzed.
    var audioMatchIssue: AudioMatchError?
    // A local MR may have a reliable starting point without a usable beat grid.
    var detectedStart: Double?

    var usesLegacyTiming: Bool {
        !cues.isEmpty && (prefersLegacyTiming ?? (rowTiming == nil))
    }

    var lastTime: Double { usesLegacyTiming ? (cues.last ?? 0) : (rowTiming?.times.values.max() ?? 0) }

    func matches(_ score: SavedScore) -> Bool {
        if usesLegacyTiming { return order == (score.arrangement == nil ? score.slices.map(\.id) : []) }
        return rowTiming?.matches(score) ?? true
    }

    var scoreOnly: Bool { source == .score }

    var videoID: String? {
        if case .youtube(let id) = source { return id }
        return nil
    }

    static func youtubeID(_ link: String) -> String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: text.contains("://") ? text : "https://" + text),
              ["https", "http"].contains(url.scheme?.lowercased()), url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        let id: String?
        switch host {
        case "youtu.be": id = parts.first
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "www.youtube-nocookie.com":
            if parts.first == "watch" { id = url.queryItems?.first { $0.name == "v" }?.value }
            else if parts.count >= 2 && ["shorts", "embed", "live"].contains(parts[0]) { id = parts[1] }
            else { return nil }
        default: return nil
        }
        guard let id, validID(id) else { return nil }
        return id
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    func audioURL(in folder: URL) -> URL? {
        guard case .audio(let ext) = source, !ext.isEmpty, ext.count <= 10,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return folder.appending(path: id.uuidString).appendingPathExtension(ext)
    }

    func page(at seconds: Double) -> Int {
        cues.firstIndex { $0 > seconds + lead } ?? cues.count
    }

    func time(for index: Int) -> Double? {
        if index == 0 { return 0 }
        return cues.indices.contains(index - 1) ? cues[index - 1] : nil
    }

    mutating func mark(page: Int, at seconds: Double) throws {
        let rounded = (seconds * 10).rounded() / 10
        guard seconds.isFinite, seconds < 1_000_000_000, page > 0,
              let prior = time(for: page - 1), rounded > prior,
              rounded < (time(for: page + 1) ?? .infinity) else { throw BackingError.outOfOrder }
        if page == cues.count + 1 { cues.append(rounded) }
        else { cues[page - 1] = rounded }
    }
}

enum BackingError: LocalizedError {
    case outOfOrder, invalidAudio, invalidVideo, missing, stale, unreadableStore, invalidLayout, invalidName
    case consentRequired, tooLate

    var errorDescription: String? {
        switch self {
        case .consentRequired: localized("Review the YouTube notice under Page turns & practice.")
        case .tooLate: localized("The second line starts after the track ends. Check the start time and tempo.")
        case .outOfOrder: localized("Set the turn time between the previous and next marks.")
        case .invalidAudio: localized("Can’t play this audio file. Choose an MP3, M4A or WAV file.")
        case .invalidVideo: localized("Check the YouTube video link.")
        case .invalidName: localized("Enter a track name.")
        case .missing: localized("This audio file is missing from your device. Import it again.")
        case .stale: localized("Your layout or playing order changed. Earlier marks are safe. Restore the original order or mark turns on a copy.")
        case .unreadableStore: localized("Couldn’t read the backing track list, so saving and deleting are paused. Close the score and open it again. If that doesn’t help, import the score again and add your tracks there. This score keeps its page turns.")
        case .invalidLayout: localized("Couldn’t determine the line layout. Return to the score and apply the layout again.")
        }
    }
}
