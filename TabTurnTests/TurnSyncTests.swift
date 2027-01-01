import UIKit
import XCTest
@testable import TabTurn

@MainActor
private final class MemoryCloud: TurnStorage {
    var account: Data? = Data("first account".utf8)
    var contents = [String: Any]()
    var calls = 0
    var writes = 0
    var refreshes = 0
    var offline = false

    func identity() throws -> Data {
        calls += 1
        guard let account else { throw TurnSyncError.unavailable }
        return account
    }
    func refresh() throws {
        refreshes += 1
        if offline { throw TurnSyncError.unavailable }
    }
    func value(for key: String) -> Any? { contents[key] }
    func set(_ data: Data, for key: String) { contents[key] = data; writes += 1 }
}

@MainActor
final class TurnSyncTests: XCTestCase {
    private let library = ScoreLibrary.shared
    private let cloud = MemoryCloud()

    private func makeBook(_ scores: [SavedScore]) throws -> Repertoire {
        let name = "test-device." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return Repertoire(sync: TurnSync(storage: cloud, defaults: defaults), scores: scores)
    }

    private func drain(_ book: Repertoire) async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(8))
        while book.sync.busy && ContinuousClock.now < limit { await Task.yield() }
        XCTAssertFalse(book.sync.busy, "Sync must quiesce without requiring a new clock sample")
    }

    private func score(_ url: URL? = nil) async throws -> SavedScore {
        let result = try await library.importPDF(from: url ?? scorePDF())
        removeAfterTest(result)
        return result
    }

    private func removeAfterTest(_ score: SavedScore) {
        addTeardownBlock {
            try await ScoreLibrary.shared.remove(score)
            UserDefaults.standard.removeObject(forKey: "display.\(score.id)")
            await BackingSession.forgetLastTrack(for: score.id)
        }
    }

    private func independentPDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 480, height: 144)).writePDF(to: url) { context in
            for number in 1...9 {
                context.beginPage()
                let ink = context.cgContext
                ink.fill(CGRect(x: 20, y: 20, width: number * 10, height: 2))
                for i in 0..<5 { ink.fill(CGRect(x: 16, y: 55 + i * 8, width: 448, height: 1)) }
            }
        }
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    @discardableResult
    private func write(_ times: [Double], for score: SavedScore, rate: Double = 1) throws -> ScoreTiming {
        var track = BackingTrack(name: "DO NOT EXPORT", source: .youtube("M7lc1UVf-VE"))
        var rows = RowTiming(score: score)
        for (index, time) in times.enumerated() { try rows.mark(visit: index + 1, at: time) }
        track.rowTiming = rows
        track.method = .line
        let store = BackingStore(score: score)
        let previous = try store.loadTiming()
        let next = ScoreTiming(track, rate: rate, continuing: previous, writer: score.id)
        try store.saveTiming(next, replacing: previous?.revision)
        return next
    }

    func testOptInSharesJustTheMarkedVisitsAndUsesRealViewportGeometry() async throws {
        let first = try await score()
        let second = try await score()
        let phone = try makeBook([first])
        let tablet = try makeBook([second])
        defer { phone.showLibrary(); tablet.showLibrary() }
        let old = UserDefaults.standard.object(forKey: YouTubeConsent.key)
        defer { UserDefaults.standard.set(old, forKey: YouTubeConsent.key) }
        UserDefaults.standard.set(true, forKey: YouTubeConsent.key)
        phone.open(first)
        let player = try XCTUnwrap(phone.backing)
        try player.addVideo("https://youtu.be/M7lc1UVf-VE", title: "DO NOT EXPORT")
        let video = try XCTUnwrap(player.video)
        video.receive(["revision": 0, "time": 0.0, "length": 195.0, "state": -1])
        player.configure(entries: Array(0...10), retained: Array(repeating: 0, count: 11), responsive: true)
        for n in 1...10 {
            player.update(time: Double(n * 4), length: 195, running: true)
            player.recordNextTurn(pageCount: 11, wide: false)
        }
        phone.sync.request(phone, refresh: true)
        XCTAssertEqual(cloud.calls, 0)
        XCTAssertTrue(cloud.contents.isEmpty)
        phone.sync.setEnabled(true, for: phone)
        try await drain(phone)
        XCTAssertNil(phone.sync.issue)
        XCTAssertEqual(cloud.writes, 1)
        let data = try XCTUnwrap(cloud.contents.values.first as? Data)
        let payload = try (data as NSData).decompressed(using: .lzfse) as Data
        let tree = try PropertyListSerialization.propertyList(from: payload, format: nil)
        let xml = try PropertyListSerialization.data(fromPropertyList: tree, format: .xml, options: 0)
        let text = String(decoding: xml, as: UTF8.self)
        for secret in ["M7lc1UVf-VE", "DO NOT EXPORT", "YouTube", "score.pdf", "%PDF", first.title, "audioMatch", Song.horizon.rawValue, Song.horizon.artist] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        UserDefaults.standard.set(false, forKey: YouTubeConsent.key)
        tablet.open(second)
        XCTAssertNil(tablet.backing?.active)
        tablet.sync.setEnabled(true, for: tablet)
        try await drain(tablet)
        XCTAssertNil(tablet.sync.issue)
        let replay = try XCTUnwrap(tablet.backing)
        XCTAssertTrue(replay.scoreOnly)
        XCTAssertFalse(replay.playing)
        XCTAssertNil(replay.video)
        XCTAssertNil(replay.audioIdentity)
        XCTAssertTrue(replay.tracks.isEmpty)
        XCTAssertEqual(replay.active?.rowTiming?.times.count, 10)
        XCTAssertEqual(tablet.backingLabels[second.id], localized("Turns saved"))
        var turns = Set<Int>()
        for size in [CGSize(width: 820, height: 1180), CGSize(width: 1194, height: 834),
                     CGSize(width: 390, height: 245), CGSize(width: 390, height: 747)] {
            replay.rewind()
            let pages = tablet.layout(for: size).pages
            XCTAssertGreaterThan(pages.count, 1)
            let entries = pages.map(\.id)
            let retained = pages.map { $0.id - $0.visibleStart }
            replay.configure(entries: entries, retained: retained, responsive: true)
            turns.insert(entries[1])
            for index in entries.indices.dropFirst() where entries[index] <= 10 {
                let boundary = Double(entries[index] * 4)
                replay.seek(boundary - 0.2)
                XCTAssertEqual(replay.page, index - 1, "\(size) \(entries)")
                replay.seek(boundary)
                XCTAssertEqual(replay.page, index, "\(size) \(entries)")
            }
        }
        XCTAssertGreaterThan(turns.count, 1)
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertEqual(cloud.refreshes, 2)
    }

    func testIndependentRowIDsRepeatedVisitsAndLocallyEditedOrderAreHandledSeparately() async throws {
        let pdf = try independentPDF()
        var phone = try await score(pdf)
        var untouched = try await score(pdf)
        var manual = try await score(pdf)
        let bytes = try Data(contentsOf: pdf)
        phone.rowSlices = [ScoreSlice(page: 2), ScoreSlice(page: 3), ScoreSlice(page: 2), ScoreSlice(page: 5)]
        phone.hasEditedOrder = true
        try await library.save(phone)
        manual.hasEditedOrder = true
        manual.rowSlices = [ScoreSlice(page: 3), ScoreSlice(page: 4)]
        try await library.save(manual)
        let original = try write([5, 11, 20], for: phone)
        let renamed = try await library.rename(untouched.id, to: "Rehearsal")
        untouched = renamed
        let key = try await library.turnKey(for: phone)
        let otherKey = try await library.turnKey(for: untouched)
        XCTAssertEqual(key, otherKey)
        let remote = try SharedTurns.unpack(try await library.packet(for: phone, matching: original.revision), key: key)
        let updated = try await library.receive(remote, for: untouched, replacing: nil)
        XCTAssertEqual(updated.title, "Rehearsal")
        XCTAssertEqual(updated.rowSlices?.map(\.page), [2, 3, 2, 5])
        let restored = try XCTUnwrap(BackingStore(score: updated).loadTiming())
        XCTAssertTrue(restored.standalone(for: updated).matches(updated))
        XCTAssertEqual(restored.rows?.times, [1: 5, 2: 11, 3: 20])
        XCTAssertEqual(try Data(contentsOf: updated.url), bytes)
        do {
            _ = try await library.receive(remote, for: manual, replacing: nil)
            XCTFail("A local edit must not be replaced")
        } catch TurnSyncError.inconsistent {}
        XCTAssertNil(try BackingStore(score: manual).loadTiming())
        var aligned = try await score(pdf)
        aligned.rowSlices = [ScoreSlice(page: 2), ScoreSlice(page: 3), ScoreSlice(page: 2), ScoreSlice(page: 5)]
        aligned.hasEditedOrder = true
        try await library.save(aligned)
        XCTAssertNotEqual(aligned.rowSlices, phone.rowSlices)
        let rebound = try await library.receive(remote, for: aligned, replacing: nil)
        XCTAssertEqual(rebound.rowSlices, aligned.rowSlices)
        XCTAssertEqual(try BackingStore(score: aligned).loadTiming()?.rows?.order, RowTiming(score: aligned).order)
    }

    /// The app can be ended between the two files that a received take replaces.
    func testATakeReceivedHalfwayIsCompletedByTheNextSync() async throws {
        let pdf = try independentPDF()
        var sender = try await score(pdf)
        sender.rowSlices = [ScoreSlice(page: 2), ScoreSlice(page: 3), ScoreSlice(page: 2), ScoreSlice(page: 5)]
        sender.hasEditedOrder = true
        try await library.save(sender)
        let marks = try write([5, 11, 20], for: sender)
        let key = try await library.turnKey(for: sender)
        let packet = try await library.packet(for: sender, matching: marks.revision)
        cloud.contents[key.name] = packet
        let remote = try SharedTurns.unpack(packet, key: key)

        let receiver = try await score(pdf)
        var ordered = receiver
        ordered.rowSlices = remote.lines
        let store = BackingStore(score: receiver)
        var arrived: Data?
        try store.saveTiming(remote.timing.aligned(to: ordered), replacing: nil) { arrived = try? Data(contentsOf: store.timingURL) }
        for ended in [receiver, ordered] {
            try FileManager.default.removeItem(at: store.timingURL)
            try arrived?.write(to: store.timingURL)
            try await library.save(ended)
            let tablet = try makeBook([ended])
            tablet.sync.setEnabled(true, for: tablet)
            try await drain(tablet)
            XCTAssertNil(tablet.sync.issue)
            let whole = try XCTUnwrap(tablet.scores.first)
            XCTAssertEqual(whole.rowSlices?.map(\.page), [2, 3, 2, 5])
            let track = try XCTUnwrap(store.loadTiming()).standalone(for: whole)
            XCTAssertTrue(track.matches(whole))
            XCTAssertEqual(track.rowTiming?.times, [1: 5, 2: 11, 3: 20])
        }
    }

    func testActivePlaybackDefersRemoteMarksThenReopeningReceivesThemAndAReset() async throws {
        let first = try await score()
        let second = try await score()
        let phone = try makeBook([first])
        let tablet = try makeBook([second])
        defer { tablet.showLibrary() }
        try write([7, 12], for: first)
        phone.sync.setEnabled(true, for: phone)
        try await drain(phone)
        tablet.sync.setEnabled(true, for: tablet)
        try await drain(tablet)
        tablet.open(second)
        let nowPlaying = try XCTUnwrap(tablet.backing)
        nowPlaying.configure(entries: [0, 1, 2], retained: [0, 0, 0], responsive: true)
        nowPlaying.togglePlay()
        XCTAssertTrue(nowPlaying.playing)
        let newer = try write([9, 16], for: first)
        phone.sync.request(phone, scoreID: first.id)
        try await drain(phone)
        tablet.sync.externalChange(NSUbiquitousKeyValueStoreServerChange, for: tablet)
        try await drain(tablet)
        XCTAssertEqual(tablet.sync.deferred, [second.id])
        XCTAssertTrue(nowPlaying === tablet.backing)
        XCTAssertTrue(nowPlaying.playing)
        XCTAssertEqual(try BackingStore(score: second).loadTiming()?.rows?.times[1], 7)
        tablet.showLibrary()
        tablet.sync.request(tablet)
        try await drain(tablet)
        XCTAssertTrue(tablet.sync.deferred.isEmpty)
        tablet.open(second)
        XCTAssertEqual(tablet.backing?.scoreTiming?.revision, newer.revision)
        XCTAssertEqual(tablet.backing?.active?.rowTiming?.times[1], 9)
        let reset = try write([], for: first)
        phone.sync.request(phone, scoreID: first.id)
        try await drain(phone)
        tablet.sync.request(tablet)
        try await drain(tablet)
        XCTAssertNil(tablet.backing?.active)
        XCTAssertNil(tablet.backingLabels[second.id])
        XCTAssertEqual(try BackingStore(score: second).loadTiming()?.revision, reset.revision)
        XCTAssertEqual(cloud.writes, 3)
        XCTAssertEqual(TurnSyncDecision.compare(local: nil, remote: reset), .receive)
        XCTAssertEqual(TurnSyncDecision.compare(local: reset, remote: newer), .send)
    }

    func testOfflineDivergenceKeepsBothAndPracticeCopyNeverAliasesTheOriginal() async throws {
        let first = try await score()
        let second = try await score()
        let phone = try makeBook([first])
        let tablet = try makeBook([second])
        try write([4, 10], for: first)
        phone.sync.setEnabled(true, for: phone)
        try await drain(phone)
        tablet.sync.setEnabled(true, for: tablet)
        try await drain(tablet)
        let a = try write([6, 12], for: first)
        let b = try write([8, 18], for: second)
        XCTAssertEqual(TurnSyncDecision.compare(local: a, remote: b), .conflict)
        phone.sync.request(phone)
        try await drain(phone)
        let before = cloud.writes
        tablet.sync.request(tablet)
        try await drain(tablet)
        XCTAssertEqual(tablet.sync.conflicts, [second.id])
        XCTAssertEqual(cloud.writes, before)
        XCTAssertEqual(try BackingStore(score: second).loadTiming()?.revision, b.revision)
        await tablet.sync.keepBoth(second, book: tablet)
        try await drain(tablet)
        XCTAssertEqual(tablet.scores.count, 2)
        let copy = try XCTUnwrap(tablet.scores.first { $0.id != second.id })
        removeAfterTest(copy)
        XCTAssertNotNil(copy.syncVariant)
        XCTAssertEqual(try BackingStore(score: copy).loadTiming()?.rows?.times[1], 6)
        XCTAssertEqual(try BackingStore(score: second).loadTiming()?.rows?.times[1], 8)
        XCTAssertTrue(tablet.sync.conflicts.isEmpty)
        XCTAssertEqual(cloud.contents.count, 2)
        phone.sync.request(phone)
        try await drain(phone)
        XCTAssertEqual(try BackingStore(score: first).loadTiming()?.rows?.times[1], 8)
        XCTAssertEqual(phone.sync.copies.count, 1)
        XCTAssertNil(phone.sync.issue)
        XCTAssertFalse(phone.sync.busy)
    }

    /// A backup restored on a second device brings the same score ID along, not only the same PDF.
    func testDevicesRestoredFromOneBackupNeverReplaceEachOthersMarks() async throws {
        let item = try await score()
        let file = BackingStore(score: item).timingURL
        try write([4, 10], for: item)
        let backup = try Data(contentsOf: file)
        func move(firstTurn times: [Double], on device: UUID) throws {
            let session = BackingSession(score: item, device: device)
            session.restoreScoreTiming()
            defer { session.disconnect() }
            for time in times {
                var track = try XCTUnwrap(session.active)
                try track.rowTiming?.mark(visit: 1, at: time)
                try session.saveEdits(track)
            }
        }
        let tablet = try makeBook([item])
        try move(firstTurn: [8, 9], on: UUID())
        tablet.sync.setEnabled(true, for: tablet)
        try await drain(tablet)
        XCTAssertEqual(cloud.writes, 1)

        try backup.write(to: file)
        let phone = try makeBook([item])
        try move(firstTurn: [6], on: UUID())
        phone.sync.setEnabled(true, for: phone)
        try await drain(phone)
        XCTAssertEqual(try BackingStore(score: item).loadTiming()?.rows?.times[1], 6)
        XCTAssertEqual(phone.sync.conflicts, [item.id])
        XCTAssertEqual(cloud.writes, 1)
    }

    func testMissingAccountSwitchAndOptOutBlockCloudWritesButNeverLocalMarks() async throws {
        let item = try await score()
        let book = try makeBook([item])
        let first = try write([7], for: item)
        cloud.account = nil
        book.sync.setEnabled(true, for: book)
        XCTAssertFalse(book.sync.enabled)
        XCTAssertEqual(book.sync.issue, .unavailable)
        XCTAssertEqual(cloud.writes, 0)
        cloud.account = Data("A".utf8)
        book.sync.setEnabled(true, for: book)
        try await drain(book)
        XCTAssertEqual(cloud.writes, 1)
        let second = try write([8], for: item)
        cloud.account = Data("B".utf8)
        book.sync.request(book)
        try await drain(book)
        XCTAssertFalse(book.sync.enabled)
        XCTAssertEqual(book.sync.issue, .wrongAccount)
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertEqual(try BackingStore(score: item).loadTiming(), second)
        XCTAssertNotEqual(second.revision, first.revision)
        let calls = cloud.calls
        book.sync.request(book, refresh: true)
        book.sync.externalChange(NSUbiquitousKeyValueStoreServerChange, for: book)
        XCTAssertEqual(cloud.calls, calls)
        book.sync.setEnabled(true, for: book)
        book.sync.setEnabled(false, for: book)
        try await drain(book)
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertNil(book.sync.issue)
    }

    func testCorruptPacketQuotaAndChangedStorePreserveBothVersions() async throws {
        let item = try await score()
        let key = try await library.turnKey(for: item)
        let book = try makeBook([item])
        let local = try write([4, 7], for: item)
        let bad = Data([0, 123])
        cloud.contents[key.name] = bad
        book.sync.setEnabled(true, for: book)
        try await drain(book)
        XCTAssertEqual(book.sync.issue, .invalid)
        XCTAssertEqual(try cloud.read(key), bad)
        let packed = try await library.packet(for: item, matching: local.revision)
        XCTAssertThrowsError(try cloud.write(packed, for: key, replacing: nil))
        cloud.contents = ["from-another-version": Data(count: SharedTurns.maxValue)]
        book.sync.request(book)
        try await drain(book)
        XCTAssertEqual(book.sync.issue, .quota)
        XCTAssertNil(try cloud.read(key))
        XCTAssertEqual(try BackingStore(score: item).loadTiming(), local)
        cloud.contents = Dictionary(uniqueKeysWithValues: (0..<1024).map { ($0.description, Data([7])) })
        XCTAssertThrowsError(try cloud.write(packed, for: key, replacing: nil))
        cloud.contents = [:]
        book.sync.request(book)
        try await drain(book)
        XCTAssertNil(book.sync.issue)
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertThrowsError(try SharedTurns.unpack(packed, key: TurnKey(digest: String(repeating: "0", count: 64))))
        XCTAssertThrowsError(try SharedTurns.unpack(Data(count: SharedTurns.maxValue + 1), key: key))
        let tooLarge = try (Data(count: SharedTurns.maxBytes + 1) as NSData).compressed(using: .lzfse)
        XCTAssertThrowsError(try SharedTurns.unpack(tooLarge as Data, key: key))
        XCTAssertThrowsError(try SharedTurns.unpack(Data(), key: key))
        XCTAssertEqual(TurnKey(name: key.name), key)
        XCTAssertNil(TurnKey(name: key.name + "."))
        XCTAssertNil(TurnKey(name: key.name + ".bad"))
        XCTAssertNil(TurnKey(name: "future." + key.name))
        XCTAssertNil(TurnKey(name: "turns1." + String(repeating: "_", count: 64)))
    }

    func testFirstLineIntroAndPracticeSpeedTravelWithoutAReferenceOrLocalLayout() async throws {
        let pdf = try independentPDF()
        let source = try await score(pdf)
        let destination = try await score(pdf)
        var track = BackingTrack(name: "local backing", source: .audio("wav"))
        var rows = RowTiming(score: source)
        try rows.setFirstLine(start: 3, end: 8, score: source)
        try rows.mark(visit: 4, at: 23)
        track.rowTiming = rows
        track.method = .firstLine
        track.lead = 0.5
        let local = ScoreTiming(track, rate: 0.75)
        try BackingStore(score: source).saveTiming(local, replacing: nil)
        let key = try await library.turnKey(for: source)
        let payload = try await library.packet(for: source, matching: local.revision)
        let cloudTake = try SharedTurns.unpack(payload, key: key)
        let target = try await library.receive(cloudTake, for: destination, replacing: nil)
        let view = Repertoire()
        view.open(target)
        defer { view.showLibrary() }
        let clock = try XCTUnwrap(view.backing)
        XCTAssertEqual(clock.rate, 0.75)
        XCTAssertEqual(clock.active?.rowTiming?.guide?.start, 3)
        XCTAssertEqual(clock.active?.rowTiming?.guide?.firstEnd, 8)
        XCTAssertEqual(clock.active?.rowTiming?.times, [4: 23])
        XCTAssertEqual(clock.active?.lead, 0.5)
        XCTAssertTrue(clock.scoreOnly)
        XCTAssertNil(clock.audioIdentity)
        XCTAssertTrue(clock.tracks.isEmpty)
        XCTAssertEqual(clock.active?.rowTiming?.order, RowTiming(score: destination).order)
        clock.configure(entries: [0, 4, 8], retained: [0, 1, 1], responsive: true)
        clock.seek(22.4)
        XCTAssertEqual(clock.page, 0)
        clock.seek(22.5)
        XCTAssertEqual(clock.page, 1)
    }

    func testDownloadsAPracticeCopyOnceAndDoesNotChangeTheOriginal() async throws {
        let source = try await score()
        let destination = try await score()
        let base = try write([5, 12], for: destination)
        let variant = UUID()
        var exported = source
        exported.syncVariant = variant
        try await library.save(exported)
        let recording = try write([7, 15], for: exported, rate: 0.75)
        let key = try await library.turnKey(for: exported)
        let originalKey = try await library.turnKey(for: destination)
        XCTAssertNotEqual(key, originalKey)
        XCTAssertEqual(TurnKey(name: key.name), key)
        XCTAssertLessThan(key.name.utf16.count, 128)
        cloud.contents[key.name] = try await library.packet(for: exported, matching: recording.revision)
        // This is the remote device's local directory. It doesn't exist on the recipient.
        try await library.save(source)
        let book = try makeBook([destination])
        book.sync.setEnabled(true, for: book)
        try await drain(book)
        XCTAssertEqual(book.sync.copies[key], destination.id)
        await book.sync.downloadCopies(for: book)
        try await drain(book)
        let copy = try XCTUnwrap(book.scores.first { $0.syncVariant == variant })
        removeAfterTest(copy)
        XCTAssertEqual(try BackingStore(score: copy).loadTiming()?.practiceRate, 0.75)
        XCTAssertEqual(try BackingStore(score: copy).loadTiming()?.rows?.times, [1: 7, 2: 15])
        XCTAssertTrue(book.sync.copies.isEmpty)
        await book.sync.downloadCopies(for: book)
        try await drain(book)
        XCTAssertEqual(book.scores.count, 2)
        XCTAssertEqual(try BackingStore(score: destination).loadTiming(), base)
        XCTAssertEqual(try Data(contentsOf: copy.url), try Data(contentsOf: destination.url))
    }

    func testDifferentFilesWithSameTitleAndAmbiguousImportsNeverReceiveTheWrongTake() async throws {
        let first = try await score()
        let duplicate = try await score()
        let other = try await score(independentPDF())
        let renamed = try await library.rename(other.id, to: first.title)
        let key = try await library.turnKey(for: first)
        let wrongKey = try await library.turnKey(for: renamed)
        XCTAssertNotEqual(key, wrongKey)
        let local = try write([6, 10], for: first)
        let book = try makeBook([first, duplicate, renamed])
        book.sync.setEnabled(true, for: book)
        try await drain(book)
        XCTAssertEqual(book.sync.issue, .inconsistent)
        XCTAssertEqual(cloud.writes, 0)
        let packet = try await library.packet(for: first, matching: local.revision)
        let remote = try SharedTurns.unpack(packet, key: key)
        do {
            _ = try await library.receive(remote, for: renamed, replacing: nil)
            XCTFail("Titles cannot identify matching scores.")
        } catch TurnSyncError.changed {}
        XCTAssertNil(try BackingStore(score: renamed).loadTiming())
        XCTAssertNil(try BackingStore(score: duplicate).loadTiming())
        XCTAssertEqual(try BackingStore(score: first).loadTiming(), local)
        XCTAssertEqual(book.sync.lastMark[first.id], 10)
        XCTAssertEqual(book.sync.duplicates.count, 1)
        await book.sync.useAsOriginal(first.id, book: book)
        try await drain(book)
        XCTAssertEqual(cloud.writes, 1)
        XCTAssertNil(book.sync.issue)
        XCTAssertNotNil(book.scores.first(where: { $0.id == duplicate.id })?.syncVariant)
        XCTAssertNil(try BackingStore(score: duplicate).loadTiming())
        XCTAssertEqual(try SharedTurns.unpack(XCTUnwrap(cloud.read(key)), key: key).timing.revision, local.revision)
    }

    func testV11WithoutHistoryMigratesAndAnEditRacingADownloadWins() async throws {
        let first = try await score()
        let other = try await score()
        let recorded = try write([4, 8], for: first)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(recorded)) as? [String: Any])
        object.removeValue(forKey: "clock")
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: BackingStore(score: first).timingURL)
        let v11 = try XCTUnwrap(BackingStore(score: first).loadTiming())
        XCTAssertEqual(v11.revision, recorded.revision)
        let key = try await library.turnKey(for: first)
        let packet = try await library.packet(for: first, matching: v11.revision)
        let remote = try SharedTurns.unpack(packet, key: key)
        let local = try write([9, 20], for: other)
        do {
            _ = try await library.receive(remote, for: other, replacing: nil)
            XCTFail("A mark saved since reading the cloud snapshot must survive.")
        } catch TurnSyncError.changed {}
        XCTAssertEqual(try BackingStore(score: other).loadTiming(), local)
        let revised = try write([7, 12], for: first)
        XCTAssertEqual(TurnSyncDecision.compare(local: v11, remote: revised), .receive)
        XCTAssertEqual(TurnSyncDecision.compare(local: revised, remote: v11), .send)
        XCTAssertEqual(TurnSyncDecision.compare(local: local, remote: revised), .conflict)
        let store = BackingStore(score: first)
        XCTAssertThrowsError(try store.saveTiming(v11, replacing: revised.revision) { throw TurnSyncError.invalid })
        XCTAssertEqual(try store.loadTiming(), revised)
    }

    func testPDFIdentityCacheIsOptInSurvivesRelaunchAndInvalidatesOnFileReplacement() async throws {
        let item = try await score(independentPDF())
        let sidecar = item.url.deletingLastPathComponent().appending(path: "turn-pdf.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        let first = try await library.turnKey(for: item)
        let cached = try Data(contentsOf: sidecar)
        let date = try sidecar.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let freshActor = ScoreLibrary()
        let afterLaunch = try await freshActor.turnKey(for: item)
        XCTAssertEqual(afterLaunch, first)
        XCTAssertEqual(try Data(contentsOf: sidecar), cached)
        XCTAssertEqual(try sidecar.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date)
        // Simulate restoration of a different file under the same ID. Only a throwaway fixture changes.
        var replacement = try Data(contentsOf: item.url)
        replacement.append(0x0a)
        try replacement.write(to: item.url, options: .atomic)
        let changed = try await freshActor.turnKey(for: item)
        XCTAssertNotEqual(first, changed)
        XCTAssertNotEqual(try Data(contentsOf: sidecar), cached)
        try Data("bad cache".utf8).write(to: sidecar, options: .atomic)
        let recovered = try await ScoreLibrary().turnKey(for: item)
        XCTAssertEqual(recovered, changed)
        XCTAssertEqual(try Data(contentsOf: item.url), replacement)
    }
}
