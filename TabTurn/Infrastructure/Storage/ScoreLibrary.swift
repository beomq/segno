import CoreGraphics
import CryptoKit
import Foundation

extension SavedScore {
    var url: URL { Self.directory(for: id).appending(path: "score.pdf") }
    /// A small picture of the first page. The shelf shows this file instead of opening the PDF.
    var coverURL: URL { Self.directory(for: id).appending(path: "cover.jpg") }
    /// The file a tab came from. It is read anew each time, so that nothing an earlier version made of it is left behind.
    var sourceURL: URL { Self.directory(for: id).appending(path: "source.gp") }

    fileprivate static let root: URL = {
        let base = URL.applicationSupportDirectory
            .resolvingSymlinksInPath().appending(path: "ScoreLibrary", directoryHint: .isDirectory)
        #if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["TABTURN_TEST_LIBRARY"], let id = UUID(uuidString: value) {
            return base.appending(path: "Test-" + id.uuidString, directoryHint: .isDirectory)
        }
        #endif
        return base
    }()

    fileprivate static func directory(for id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }
}

enum ScoreLibraryError: LocalizedError {
    case invalidPDF
    case encryptedPDF
    case invalidTitle
    case invalidSlices
    case invalidMetadata
    case missingScore
    case unsafePath
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .invalidPDF: localized("This PDF is damaged or invalid.")
        case .encryptedPDF: localized("Encrypted PDFs can’t be imported.")
        case .invalidTitle: localized("Enter a score title.")
        case .invalidSlices: localized("This section isn’t valid. Check the page and its top and bottom edges.")
        case .invalidMetadata: localized("The saved score information is damaged.")
        case .missingScore: localized("This score is missing from the library.")
        case .unsafePath: localized("Files outside the library can’t be accessed.")
        case .storage(let message): message
        }
    }
}

/// Each UUID directory owns exactly one PDF and its atomically replaced metadata.
/// There is no in-memory catalog: another instance (or app launch) reads the same edits.
actor ScoreLibrary {
    static let shared = ScoreLibrary()
    private struct PDFIdentity: Codable {
        let generation: Data
        let digest: String

        /// A generation token changes with the PDF contents, including changes
        /// of the same length. Unsupported volumes simply fall back to hashing.
        static func generation(of url: URL) -> Data? {
            guard let values = try? url.resourceValues(forKeys: [.generationIdentifierKey, .fileSizeKey]),
                  let token = values.generationIdentifier, let size = values.fileSize,
                  let encoded = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
            else { return nil }
            var result = Data(String(size).utf8)
            result.append(encoded)
            return result
        }
    }
    private var digests = [UUID: PDFIdentity]()

    private struct Record: Codable {
        let score: SavedScore
        let pageCount: Int
    }

    func list() throws -> [SavedScore] {
        do {
            try Self.checkPath(SavedScore.root)
            guard FileManager.default.fileExists(atPath: SavedScore.root.path) else { return [] }
            let directories = try FileManager.default.contentsOfDirectory(
                at: SavedScore.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
            var scores: [SavedScore] = []
            for directory in directories {
                guard let id = UUID(uuidString: directory.lastPathComponent) else { continue }
                // An interrupted import has no published metadata and is not a score.
                do {
                    let record = try readRecord(id)
                    try validate(record.score, pageCount: record.pageCount)
                    scores.append(record.score)
                } catch {
                    // One damaged or unavailable item must not hide the rest of the library.
                    continue
                }
            }
            return scores.sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
        } catch let error as ScoreLibraryError {
            throw error
        } catch {
            throw ScoreLibraryError.storage(localized("Couldn’t load the score list. %1$@", error.localizedDescription))
        }
    }

    /// The library never has to build the timeline, decode all row IDs or open the PDF.
    func backingLabels(for scores: [SavedScore]) -> [UUID: String] {
        struct SourceOnly: Decodable { let source: BackingTrack.Source }
        struct Summary: Decodable { let recorded: Bool }
        var labels: [UUID: String] = [:]
        for score in scores {
            let store = BackingStore(score: score)
            let index = store.folder.appending(path: "backings.json")
            var parts: [String] = []
            if FileManager.default.fileExists(atPath: store.timingURL.path) {
                do {
                    try Self.checkPath(store.timingURL)
                    let summary = try JSONDecoder().decode(Summary.self, from: Data(contentsOf: store.timingURL))
                    if summary.recorded { parts.append(localized("Turns saved")) }
                } catch { parts.append(localized("Check saved marks")) }
            }
            if FileManager.default.fileExists(atPath: index.path) {
                do {
                    try Self.checkPath(index)
                    let items = try JSONDecoder().decode([SourceOnly].self, from: Data(contentsOf: index))
                    let types = Set(items.compactMap { item -> String? in
                        switch item.source {
                        case .score: nil
                        case .audio: localized("Audio")
                        case .youtube: "YouTube"
                        }
                    })
                    parts += types.sorted()
                } catch { parts.append(localized("Check backing track")) }
            }
            if !parts.isEmpty { labels[score.id] = parts.joined(separator: " · ") }
        }
        return labels
    }

    func rename(_ id: UUID, to title: String) throws -> SavedScore {
        var current = try readRecord(id).score
        current.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try save(current)
        return current
    }

    private struct PracticeCopy: Sendable {
        let label: String
        let timing: ScoreTiming?
        var variant: UUID?
    }

    /// Unlike the editable conversion of a printed arrangement, a practice copy
    /// keeps every occurrence ID. Publish metadata only after its new clock is safe.
    func practiceCopy(of original: SavedScore, using timing: ScoreTiming?, rate: Double) throws -> SavedScore {
        let stored = try readRecord(original.id).score
        guard stored == original else { throw ScoreTimingError.changed }
        var copied: ScoreTiming?
        if let timing {
            let track = timing.standalone(for: stored)
            guard timing.valid, track.hasRecordedTiming, track.matches(stored),
                  ScoreTiming.localRates.contains(rate) else { throw BackingError.stale }
            copied = ScoreTiming(track, rate: rate)
        }
        let label = timing == nil ? localized("New timing") : "\(rate.formatted())×"
        return try importPDF(from: stored.url, copyOf: stored, practice: PracticeCopy(label: label, timing: copied))
    }

    func importPDF(from source: URL, copyOf original: SavedScore? = nil) throws -> SavedScore {
        try importPDF(from: source, copyOf: original, practice: nil)
    }

    /// Reads a Guitar Pro file and keeps it as it came.
    func importTab(from source: URL) throws -> SavedScore {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        var data = Data(), coordinationError: NSError?, readError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do {
                guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= TabFile.limit else { throw TabFileError.tooLarge }
                data = try Data(contentsOf: url)
            } catch { readError = error }
        }
        if let error = coordinationError ?? readError { throw error }
        let tune = try TabFile.read(data)
        guard let track = tune.firstPlayable else { throw TabFileError.noStrings }
        let part = TabPart(track: track, words: tune.singer(for: track)), cover = try TabCover.pdf(tune, part: part)
        let id = UUID(), directory = SavedScore.directory(for: id)
        try Self.checkPath(directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let title = [tune.title, source.deletingPathExtension().lastPathComponent].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var score = SavedScore(id: id, title: title.first { !$0.isEmpty } ?? localized("Imported score"), slices: [ScoreSlice(page: 1)])
            score.rowSlices = TabCover.bars(of: tune, track: track)
            score.tab = part
            score.lineScanVersion = SavedScore.currentLineScan
            try cover.write(to: score.url)
            try data.write(to: score.sourceURL)
            let (paper, _, document) = try inspect(score.url)
            score.paper = paper
            try validate(score, pageCount: paper.count)
            writeCover(of: document, for: score)
            try writeScore(score, pageCount: paper.count)
            return score
        } catch {
            try FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Start from the stored PDF, never from the old cards. New visit IDs have
    /// their own sync identity, so a previous recording cannot retime the copy.
    func rescanCopy(of score: SavedScore) throws -> SavedScore {
        let stored = try readRecord(score.id).score
        guard stored == score, stored.canRescanCopy else { throw ScoreTimingError.changed }
        return try importPDF(from: stored.url, copyOf: stored, practice: nil, rescan: true)
    }

    private func importPDF(from source: URL, copyOf original: SavedScore?, practice: PracticeCopy?,
                           rescan: Bool = false) throws -> SavedScore {
        guard source.isFileURL else { throw ScoreLibraryError.invalidPDF }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let directory = SavedScore.directory(for: id)
        do {
            try Self.checkPath(directory)
            try FileManager.default.createDirectory(
                at: SavedScore.root, withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                let pdf = directory.appending(path: "score.pdf")
                var coordinationError: NSError?
                var copyError: (any Error)?
                NSFileCoordinator().coordinate(
                    readingItemAt: source, options: [], error: &coordinationError
                ) { readableURL in
                    do { try FileManager.default.copyItem(at: readableURL, to: pdf) }
                    catch { copyError = error }
                }
                if let coordinationError { throw coordinationError }
                if let copyError { throw copyError }
                let (paper, recognized, document) = try inspect(pdf)
                let count = paper.count
                let name = source.deletingPathExtension().lastPathComponent
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                var score = SavedScore(id: id, title: name.isEmpty ? localized("Imported score") : name,
                                       slices: (1...count).map { ScoreSlice(page: $0) })
                score.paper = paper
                score.hasEditedOrder = original != nil
                if original != nil { score.syncVariant = practice?.variant ?? id }
                if let original {
                    let titles = Set(try list().map(\.title))
                    if let practice {
                        score.arrangement = original.arrangement
                        let suffix = " · " + practice.label
                        let base = String(original.title.prefix(max(1, Self.copyTitleLimit - suffix.count))) + suffix
                        score.title = titles.contains(base) ? Self.copyTitle(of: base, avoiding: titles) : base
                    } else {
                        score.title = Self.copyTitle(of: original.title, avoiding: titles)
                    }
                }
                if let original, !rescan {
                    score.paper?[0].opening = original.paper?.first?.opening
                    score.slices = original.slices
                    score.rowSlices = original.rowSlices
                    score.lineScanVersion = original.lineScanVersion
                    score.printedTempo = original.printedTempo
                    score.printedMeter = original.printedMeter
                } else if let recognized, original == nil {
                    score.title = "\(recognized.rawValue) · \(recognized.artist)"
                    score.arrangement = recognized
                } else {
                    let (rows, signs) = try ScoreScan.analyze(score.slices, paper: paper, in: document, source: pdf)
                    score.paper?[0].opening = signs.first?.opening
                    score.printedTempo = signs.first?.openingTempo
                    score.printedMeter = signs.first?.printedMeter
                    score.rowSlices = PDFLayout.played(rows, signs: signs, joinMargins: true)
                    score.lineScanVersion = SavedScore.currentLineScan
                }
                try validate(score, pageCount: count)
                if let timing = practice?.timing {
                    guard timing.standalone(for: score).matches(score) else { throw BackingError.stale }
                    try BackingStore(score: score).saveTiming(timing, replacing: nil)
                }
                writeCover(of: document, for: score)
                try writeScore(score, pageCount: count)
                return score
            } catch {
                // Never publish an import whose PDF or metadata could not be validated.
                try FileManager.default.removeItem(at: directory)
                throw error
            }
        } catch let error as ScoreLibraryError {
            throw error
        } catch {
            throw ScoreLibraryError.storage(localized("Couldn’t import PDF. %1$@", error.localizedDescription))
        }
    }

    /// Draws the cover of a score saved before covers existed. Call it when that score is opened,
    /// never while listing. Returns whether a new file was written.
    func addMissingCover(to score: SavedScore) -> Bool {
        guard !FileManager.default.fileExists(atPath: score.coverURL.path),
              let document = CGPDFDocument(score.url as CFURL), document.isUnlocked else { return false }
        return writeCover(of: document, for: score)
    }

    /// A score without a cover is still complete: the shelf draws a placeholder for it,
    /// so a cover that cannot be written never fails the import.
    @discardableResult
    private func writeCover(of document: CGPDFDocument, for score: SavedScore) -> Bool {
        guard (try? Self.checkPath(score.coverURL)) != nil, let data = ScoreCover.jpeg(of: document) else { return false }
        return (try? data.write(to: score.coverURL, options: .atomic)) != nil
    }

    static let copyTitleLimit = 120

    /// First free "<base> 사본", "<base> 사본 2", ... within the title limit. Copying a copy
    /// reuses its base instead of piling suffixes; saved titles are only compared, never changed.
    static func copyTitle(of title: String, avoiding taken: Set<String>) -> String {
        var head = Substring(title)
        if let space = head.lastIndex(of: " ") {
            let tail = head[head.index(after: space)...]
            if let n = Int(tail), n >= 2, String(n) == tail { head = head[..<space] }
        }
        var base = title
        // A saved name may have been created in another app language.
        for ending in [" 사본", " Copy", " コピー", " Copia", " Cópia"] where head.hasSuffix(ending) {
            let stem = head.dropLast(ending.count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stem.isEmpty { base = stem }
            break
        }
        let word = localized("Copy")
        var number = 1
        while true {
            let suffix = number == 1 ? " " + word : " " + word + " \(number)"
            let room = max(copyTitleLimit - suffix.count, 0)
            let candidate = base.prefix(room).trimmingCharacters(in: .whitespacesAndNewlines) + suffix
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }

    /// Repeat signs and resting rows of the stored PDF. Slow: it draws every page it reads.
    func signs(of rows: [ScoreSlice], in score: SavedScore) throws -> [RowSigns] {
        do {
            try Task.checkCancellation()
            try Self.checkPath(score.url)
            guard let document = CGPDFDocument(score.url as CFURL), document.isUnlocked else {
                throw ScoreLibraryError.missingScore
            }
            let signs = try ScoreScan.read(rows, in: document, source: score.url)
            try Task.checkCancellation()
            return signs
        } catch let error as CancellationError {
            throw error
        } catch let error as ScoreLibraryError {
            throw error
        } catch {
            throw ScoreLibraryError.storage(localized("Couldn’t read repeat signs. %1$@", error.localizedDescription))
        }
    }

    func save(_ score: SavedScore) throws {
        do {
            let record = try readRecord(score.id)
            try validate(score, pageCount: record.pageCount)
            try writeScore(score, pageCount: record.pageCount)
        } catch let error as ScoreLibraryError {
            throw error
        } catch {
            throw ScoreLibraryError.storage(localized("Couldn’t save score edits. %1$@", error.localizedDescription))
        }
    }

    func remove(_ score: SavedScore) throws {
        do {
            _ = try readRecord(score.id)
            // The path is derived solely from the UUID, never from a title or an imported URL.
            try FileManager.default.removeItem(at: SavedScore.directory(for: score.id))
            digests[score.id] = nil
        } catch let error as ScoreLibraryError {
            throw error
        } catch {
            throw ScoreLibraryError.storage(localized("Couldn’t delete the score. %1$@", error.localizedDescription))
        }
    }

    nonisolated static func checkPath(_ url: URL) throws {
        // URL equality includes directory hints/encoding. Compare decoded, normalized paths.
        let path = (url.path(percentEncoded: false) as NSString).standardizingPath
        let resolved = (url.resolvingSymlinksInPath().path(percentEncoded: false) as NSString)
            .standardizingPath
        guard path == resolved else {
            throw ScoreLibraryError.unsafePath
        }
    }

    private func readRecord(_ id: UUID) throws -> Record {
        let metadata = SavedScore.directory(for: id).appending(path: "score.json")
        try Self.checkPath(metadata)
        guard FileManager.default.fileExists(atPath: metadata.path) else {
            throw ScoreLibraryError.missingScore
        }
        let data = try Data(contentsOf: metadata)
        let record: Record
        do { record = try JSONDecoder().decode(Record.self, from: data) }
        catch { throw ScoreLibraryError.invalidMetadata }
        guard record.score.id == id, record.pageCount > 0 else {
            throw ScoreLibraryError.invalidMetadata
        }
        try Self.checkPath(record.score.url)
        guard FileManager.default.isReadableFile(atPath: record.score.url.path) else {
            throw ScoreLibraryError.missingScore
        }
        return record
    }

    private func writeScore(_ score: SavedScore, pageCount: Int) throws {
        let metadata = SavedScore.directory(for: score.id).appending(path: "score.json")
        try Self.checkPath(metadata)
        try JSONEncoder().encode(Record(score: score, pageCount: pageCount))
            .write(to: metadata, options: .atomic)
    }

    private func validate(_ score: SavedScore, pageCount: Int) throws {
        guard !score.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ScoreLibraryError.invalidTitle
        }
        for slices in [score.slices] + (score.rowSlices.map { [$0] } ?? []) {
            guard !slices.isEmpty, Set(slices.map(\.id)).count == slices.count,
                  slices.allSatisfy({ $0.isValid(pageCount: pageCount) }) else {
                throw ScoreLibraryError.invalidSlices
            }
        }
    }

    private func inspect(_ url: URL) throws -> ([PageGeometry], Song?, CGPDFDocument) {
        try Self.checkPath(url)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.starts(with: Data("%PDF-".utf8)),
              data.suffix(1024).range(of: Data("%%EOF".utf8)) != nil,
              let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider) else { throw ScoreLibraryError.invalidPDF }
        guard !document.isEncrypted, document.isUnlocked else { throw ScoreLibraryError.encryptedPDF }
        guard document.numberOfPages > 0 else { throw ScoreLibraryError.invalidPDF }
        let song = Song.recognize(data)
        var paper: [PageGeometry] = []
        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index) else { throw ScoreLibraryError.invalidPDF }
            let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
            guard [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite),
                  !box.isEmpty, !box.isNull, page.rotationAngle % 90 == 0 else {
                throw ScoreLibraryError.invalidPDF
            }
            paper.append(PageGeometry(page, song: song))
        }
        return (paper, song, document)
    }
}

extension Song {
    fileprivate static func recognize(_ pdf: Data) -> Song? {
        // Only an exact edition has the staff coordinates stored in Score.swift.
        guard pdf.count == 858451 || pdf.count == 195071 else { return nil }
        return recognize(digest: SHA256.hash(data: pdf).map { String(format: "%02x", $0) }.joined())
    }
}

// MARK: - Portable turn timing

extension ScoreLibrary {
    /// Only reached with sync enabled. A cold start can reuse a matching
    /// generation without loading PDF bytes. The sidecar is expendable.
    func turnKey(for score: SavedScore) throws -> TurnKey {
        let url = score.url
        try Self.checkPath(url)
        let stamp = PDFIdentity.generation(of: url)
        let cache = url.deletingLastPathComponent().appending(path: "turn-pdf.json")
        let safeCache = (try? Self.checkPath(cache)) != nil
        if let stamp {
            let stored = digests[score.id] ?? (safeCache ? try? JSONDecoder().decode(PDFIdentity.self, from: Data(contentsOf: cache)) : nil)
            if let stored, stored.generation == stamp {
                let key = TurnKey(digest: stored.digest, variant: score.syncVariant)
                if TurnKey(name: key.name) == key {
                    digests[score.id] = stored
                    return key
                }
            }
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if let stamp {
            guard stamp == PDFIdentity.generation(of: score.url) else { throw TurnSyncError.changed }
            let result = PDFIdentity(generation: stamp, digest: digest)
            digests[score.id] = result
            if safeCache { try? JSONEncoder().encode(result).write(to: cache, options: .atomic) }
        }
        return TurnKey(digest: digest, variant: score.syncVariant)
    }

    /// Old libraries may have several independent takes for one PDF. Keep
    /// the one chosen by the musician on the primary key and separate the rest.
    func distinguishCopy(_ score: SavedScore, sharing key: TurnKey) throws -> SavedScore {
        let stored = try readRecord(score.id)
        guard stored.score == score, try turnKey(for: score) == key else { throw TurnSyncError.changed }
        var copy = score
        copy.syncVariant = key.variant == score.id ? UUID() : score.id
        try writeScore(copy, pageCount: stored.pageCount)
        return copy
    }

    /// Inspect an independent import before using a remote timeline. Protect old manual
    /// takes still held in the media list even if this device hasn't opened the score yet.
    func currentTurns(for score: SavedScore) throws -> ScoreTiming? {
        let store = BackingStore(score: score)
        if let current = try store.loadTiming() { return current }
        if try store.load().contains(where: { ScoreTiming.imported($0, for: score) != nil }) {
            throw TurnSyncError.inconsistent
        }
        return nil
    }

    func packet(for score: SavedScore, matching revision: UUID, expected key: TurnKey? = nil) throws -> Data {
        let record = try readRecord(score.id)
        guard record.score == score,
              let timing = try BackingStore(score: score).loadTiming(),
              timing.revision == revision else { throw TurnSyncError.changed }
        let actual = try turnKey(for: score)
        guard key == nil || key == actual else { throw TurnSyncError.changed }
        return try SharedTurns(key: actual, score: score, timing: timing).packed()
    }

    func decodedTurns(_ bytes: Data, for key: TurnKey) throws -> SharedTurns {
        try SharedTurns.unpack(bytes, key: key)
    }

    /// Apply a remote line order only to an untouched scan. A manual edit or a
    /// differently arranged take is never silently replaced.
    func receive(_ shared: SharedTurns, for score: SavedScore, replacing revision: UUID?) throws -> SavedScore {
        let current = try readRecord(score.id)
        let key = try turnKey(for: score)
        guard shared.key == key.name, current.score == score else { throw TurnSyncError.changed }
        let store = BackingStore(score: score)
        let original = try currentTurns(for: score)
        guard original?.revision == revision else { throw TurnSyncError.changed }
        var updated = score
        let incoming = shared.timing
        if let lines = shared.lines {
            guard score.arrangement == nil, !lines.isEmpty, incoming.recorded else { throw TurnSyncError.invalid }
            var source = score
            source.rowSlices = lines
            try validate(source, pageCount: current.pageCount)
            guard incoming.standalone(for: source).matches(source) else { throw TurnSyncError.invalid }
            let same = (score.rowSlices ?? score.slices).elementsEqual(lines, by: { $0.sameRegion(as: $1) })
            if !same {
                guard score.hasEditedOrder == false, original?.recorded != true else { throw TurnSyncError.inconsistent }
                updated.rowSlices = lines
            }
        } else if incoming.recorded && score.arrangement == nil {
            throw TurnSyncError.invalid
        }
        let aligned = try incoming.aligned(to: updated)
        guard aligned.standalone(for: updated).matches(updated) else { throw TurnSyncError.inconsistent }
        // The revision check serializes a local tap racing a download. Keep the original
        // metadata on disk unless a new playing order actually has to be published.
        do {
            try store.saveTiming(aligned, replacing: revision) {
                if updated != score { try self.writeScore(updated, pageCount: current.pageCount) }
            }
        } catch {
            if updated != score { try writeScore(score, pageCount: current.pageCount) }
            throw error
        }
        return updated
    }

    private func independentCopy(_ remote: SharedTurns, from score: SavedScore,
                                 variant: UUID? = nil) throws -> SavedScore {
        let record = try readRecord(score.id)
        guard record.score == score, remote.timing.recorded else { throw TurnSyncError.changed }
        var source = score
        if let lines = remote.lines {
            source.arrangement = nil
            source.rowSlices = lines
            try validate(source, pageCount: record.pageCount)
        } else if source.arrangement == nil {
            // A hand-edited version of a recognized arrangement may have hidden its original mapping.
            source.arrangement = remote.timing.rows?.song
            guard let song = source.arrangement, song == (try inspect(score.url)).1 else {
                throw TurnSyncError.inconsistent
            }
        }
        guard remote.timing.standalone(for: source).matches(source) else { throw TurnSyncError.invalid }
        let rate = remote.timing.practiceRate
        let copy = PracticeCopy(label: rate == 1 ? localized("iCloud copy") : "\(rate.formatted())×",
                                timing: remote.timing, variant: variant)
        return try importPDF(from: score.url, copyOf: source, practice: copy)
    }

    func downloadCopy(_ bytes: Data, key: TurnKey, from score: SavedScore) throws -> SavedScore {
        guard let variant = key.variant, try turnKey(for: score).digest == key.digest,
              !(try list()).contains(where: { $0.syncVariant == variant }) else { throw TurnSyncError.changed }
        return try independentCopy(SharedTurns.unpack(bytes, key: key), from: score, variant: variant)
    }

    /// Keep both performances. Publish a separate score for the iCloud take first.
    /// Only a successful save acknowledges both histories. A failed save is retryable.
    func resolveConflict(_ bytes: Data, key: TurnKey, for score: SavedScore, writer: UUID) throws -> SavedScore? {
        guard try turnKey(for: score) == key, try readRecord(score.id).score == score,
              let local = try currentTurns(for: score) else { throw TurnSyncError.changed }
        let remote = try SharedTurns.unpack(bytes, key: key)
        guard TurnSyncDecision.compare(local: local, remote: remote.timing) == .conflict else {
            throw TurnSyncError.changed
        }
        let merged = ScoreTiming(local.standalone(for: score), rate: local.practiceRate,
                                 continuing: local, writer: writer, merging: remote.timing)
        _ = try SharedTurns(key: key, score: score, timing: merged).packed()
        let copy = remote.timing.recorded ? try independentCopy(remote, from: score) : nil
        do {
            try BackingStore(score: score).saveTiming(merged, replacing: local.revision)
            return copy
        } catch {
            if let copy { try? remove(copy) }
            throw error
        }
    }
}
