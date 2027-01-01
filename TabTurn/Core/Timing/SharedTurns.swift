import Compression
import CryptoKit
import Foundation

/// Two imports of the same bytes have different score IDs and different row IDs.
/// Only the PDF digest and the optional ID of an independent copy identify a take.
struct TurnKey: Hashable, Sendable {
    let digest: String
    var variant: UUID?

    var name: String { Self.prefix + digest + (variant.map { "." + $0.uuidString } ?? "") }
    static let prefix = "turns1."

    init(digest: String, variant: UUID? = nil) {
        self.digest = digest
        self.variant = variant
    }

    init?(name: String) {
        guard name.hasPrefix(Self.prefix) else { return nil }
        let parts = name.dropFirst(Self.prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, parts[0].count == 64,
              parts[0].allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        digest = String(parts[0])
        if parts.count == 2 {
            guard let id = UUID(uuidString: String(parts[1])) else { return nil }
            variant = id
        }
        guard self.name == name else { return nil }
    }
}

/// A revision can advance on several devices offline. Only accept a remote revision
/// if it includes all known local edits. Wall clock and notification order don't decide.
struct TurnHistory: Equatable, Codable, Sendable {
    private(set) var versions: [UUID: UInt64] = [:]

    /// A restored backup puts the same score ID on a second device. Each device counts its own edits.
    static func writer(for score: UUID, on device: UUID?) -> UUID {
        guard let device else { return score }
        let digest = SHA256.hash(data: Data((device.uuidString + score.uuidString).utf8))
        return digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    func advanced(by writer: UUID) -> Self {
        var next = self
        if next.versions[writer, default: 0] < UInt64.max {
            next.versions[writer, default: 0] += 1
        }
        return next
    }

    func merged(with other: Self) -> Self {
        Self(versions: versions.merging(other.versions, uniquingKeysWith: max))
    }

    var valid: Bool {
        !versions.isEmpty && versions.values.allSatisfy { $0 > 0 }
    }

    func includes(_ other: Self) -> Bool {
        other.versions.allSatisfy { versions[$0.key, default: 0] >= $0.value }
    }
}

enum TurnSyncError: Error {
    case invalid, inconsistent, quota, changed, unavailable, wrongAccount
}

enum TurnSyncDecision: Equatable {
    case unchanged, send, receive, conflict

    static func compare(local: ScoreTiming?, remote: ScoreTiming?) -> Self {
        guard let local else { return remote == nil ? .unchanged : .receive }
        guard let remote else { return local.recorded ? .send : .unchanged }
        if local.revision == remote.revision { return .unchanged }
        let ours = local.history, theirs = remote.history
        if ours != theirs {
            if ours.includes(theirs) { return .send }
            if theirs.includes(ours) { return .receive }
        }
        return .conflict
    }
}

/// The wire type deliberately has no PDF, title, file path, media, layout preference,
/// YouTube link or permission. Repeats keep distinct visits, including identical crops.
struct SharedTurns: Sendable {
    let key: String
    let timing: ScoreTiming
    let lines: [ScoreSlice]?

    init(key: TurnKey, score: SavedScore, timing: ScoreTiming) throws {
        let track = timing.standalone(for: score)
        guard timing.history.versions.count <= 256 else { throw TurnSyncError.quota }
        guard timing.valid, track.matches(score), track.hasRecordedTiming == timing.recorded,
              !track.usesLegacyTiming else { throw TurnSyncError.inconsistent }
        self.key = key.name
        self.timing = timing
        lines = score.arrangement == nil && timing.recorded ? (score.rowSlices ?? score.slices) : nil
    }

    /// Whitelist transport fields. A future local model change cannot start
    /// uploading new fields, filenames, or attachment details by accident.
    struct Packet: Codable, Sendable {
        let schema: Int
        let key: String
        let revision: UUID
        let history: TurnHistory
        let method: RecordingMethod?
        let lead: Double
        let linked: Bool
        let practiceRate: Double
        let marks: RowTiming.Marks?
        let lines: [ScoreSlice]?
    }

    private init(_ packet: Packet, matching key: TurnKey) throws {
        guard packet.schema == 1, packet.key == key.name, packet.history.valid,
              packet.history.versions.count <= 256, (0...5).contains(packet.lead),
              ScoreTiming.localRates.contains(packet.practiceRate) else { throw TurnSyncError.invalid }
        self.key = packet.key
        lines = packet.lines
        var rows: RowTiming?
        if let marks = packet.marks {
            var template = SavedScore(title: "", slices: [])
            if let lines {
                guard !lines.isEmpty, Set(lines.map(\.id)).count == lines.count,
                      lines.allSatisfy({ $0.isValid(pageCount: Int.max) }) else { throw TurnSyncError.invalid }
                template.rowSlices = lines
            } else {
                guard let song = Song.recognize(digest: key.digest) else { throw TurnSyncError.invalid }
                template.arrangement = song
            }
            rows = try RowTiming(marks: marks, score: template)
        } else if lines != nil { throw TurnSyncError.invalid }
        timing = ScoreTiming(restoring: packet, rows: rows)
    }

    /// The key-value store has a 1 MB total limit. Limit decoded data independently.
    static let maxBytes = 4 * 1024 * 1024
    static let maxValue = 960_000

    func packed() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let packet = Packet(schema: 1, key: key, revision: timing.revision, history: timing.history,
                            method: timing.method, lead: timing.lead, linked: timing.linked,
                            practiceRate: timing.practiceRate,
                            marks: timing.recorded ? timing.rows.map(RowTiming.Marks.init) : nil,
                            lines: lines)
        let plain = try encoder.encode(packet)
        guard plain.count <= Self.maxBytes else { throw TurnSyncError.quota }
        let compressed = try (plain as NSData).compressed(using: .lzfse) as Data
        guard compressed.count <= Self.maxValue else { throw TurnSyncError.quota }
        return compressed
    }

    static func unpack(_ input: Data, key: TurnKey) throws -> Self {
        guard !input.isEmpty, input.count <= maxValue else { throw TurnSyncError.invalid }
        // Limit expansion before decoding. Grow the buffer only for large scores.
        var capacity = min(maxBytes + 1, max(16384, input.count * 3))
        while true {
            var output = Data(count: capacity)
            let count = output.withUnsafeMutableBytes { destination in
                input.withUnsafeBytes { source in
                    compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                              source.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                              nil, COMPRESSION_LZFSE)
                }
            }
            guard count > 0, count <= maxBytes else { throw TurnSyncError.invalid }
            if count < capacity {
                output.count = count
                return try Self(PropertyListDecoder().decode(Packet.self, from: output), matching: key)
            }
            capacity = min(maxBytes + 1, capacity * 2)
        }
    }
}
