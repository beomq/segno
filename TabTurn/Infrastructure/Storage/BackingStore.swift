import AVFoundation
import Foundation

/// The companion files live beside score.json. Removing a score removes its backing files too.
struct BackingStore {
    let folder: URL
    private var index: URL { folder.appending(path: "backings.json") }

    init(score: SavedScore) {
        folder = score.url.deletingLastPathComponent()
    }

    func load() throws -> [BackingTrack] {
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        return try JSONDecoder().decode([BackingTrack].self, from: Data(contentsOf: index))
    }

    func save(_ tracks: [BackingTrack]) throws {
        // Never turn an unreadable or newer-format index into an empty replacement.
        if FileManager.default.fileExists(atPath: index.path) { _ = try load() }
        try JSONEncoder().encode(tracks).write(to: index, options: .atomic)
    }

    /// Another window may have changed the list since this one read it. Change what is there now.
    @MainActor func update(_ change: (inout [BackingTrack]) throws -> Void) throws -> [BackingTrack] {
        var tracks = try load()
        try change(&tracks)
        try save(tracks)
        return tracks
    }

    func importAudio(_ url: URL, method: RecordingMethod = .screen) async throws -> BackingTrack {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var track = BackingTrack(name: url.deletingPathExtension().lastPathComponent, source: .audio(url.pathExtension))
        guard url.isFileURL, let target = track.audioURL(in: folder) else { throw BackingError.invalidAudio }
        var coordination: NSError?
        var copying: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordination) { readable in
            do { try FileManager.default.copyItem(at: readable, to: target) } catch { copying = error }
        }
        if let error = coordination ?? copying { throw error }
        do {
            let asset = AVURLAsset(url: target)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0, try await asset.load(.isPlayable),
                  try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw BackingError.invalidAudio }
            try Task.checkCancellation()
            track.mediaDuration = seconds
            track.method = method
            return track
        } catch {
            try FileManager.default.removeItem(at: target)
            throw error
        }
    }
}

extension BackingStore {
    var timingURL: URL { folder.appending(path: "score-timing.json") }

    /// Serialize revision checks and atomic replacement across reader windows.
    private static let timingLock = NSLock()

    func loadTiming() throws -> ScoreTiming? {
        try Self.timingLock.withLock { try readTiming() }
    }

    private func readTiming() throws -> ScoreTiming? {
        try ScoreLibrary.checkPath(timingURL)
        do {
            let data = try Data(contentsOf: timingURL)
            let timing = try JSONDecoder().decode(ScoreTiming.self, from: data)
            guard timing.valid else { throw ScoreTimingError.unreadable }
            return timing
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch { throw ScoreTimingError.unreadable }
    }

    func saveTiming(_ timing: ScoreTiming, replacing revision: UUID?,
                    publish: () throws -> Void = {}) throws {
        guard timing.valid else { throw ScoreTimingError.unreadable }
        let data = try JSONEncoder().encode(timing)
        try Self.timingLock.withLock {
            let previous = try readTiming()
            guard previous?.revision == revision else { throw ScoreTimingError.changed }
            try data.write(to: timingURL, options: .atomic)
            do { try publish() }
            catch {
                if let previous { try JSONEncoder().encode(previous).write(to: timingURL, options: .atomic) }
                else { try FileManager.default.removeItem(at: timingURL) }
                throw error
            }
        }
    }
}
