import Foundation
import Observation
import UIKit

/// One drain per window. Taps queue just their own score; imports, foregrounding
/// and iCloud notifications reconcile the shelf. Playback ticks never enter here.
@MainActor @Observable
final class TurnSync {
    private static let accountKey = "turns.account.v1"
    private let defaults: UserDefaults
    private let storage: any TurnStorage
    private(set) var enabled: Bool
    private(set) var busy = false
    private(set) var issue: TurnSyncError?
    private(set) var conflicts = Set<UUID>()
    private(set) var duplicates = [TurnKey: [UUID]]()
    private(set) var lastMark = [UUID: Double]()
    private(set) var deferred = Set<UUID>()
    private(set) var copies = [TurnKey: UUID]()
    private(set) var checked = false
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var all = false
    @ObservationIgnored private var refresh = false
    @ObservationIgnored private var pending = Set<UUID>()
    @ObservationIgnored private var keys = [UUID: TurnKey]()
    @ObservationIgnored private var problems = [UUID: TurnSyncError]()

    init(storage: (any TurnStorage)? = nil, defaults: UserDefaults = .standard) {
        #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if let raw = env["TABTURN_TEST_SYNC"], let id = UUID(uuidString: raw),
           let local = env["TABTURN_TEST_LIBRARY"], UUID(uuidString: local) != nil,
           let settings = UserDefaults(suiteName: "test-preferences." + local) {
            self.defaults = settings
            self.storage = SimulatorTurnStore(id)
            enabled = settings.data(forKey: Self.accountKey) != nil
            return
        }
        #endif
        self.defaults = defaults
        enabled = defaults.data(forKey: Self.accountKey) != nil
        self.storage = storage ?? CloudTurnStore()
    }

    func setEnabled(_ value: Bool, for book: Repertoire) {
        epoch += 1
        defaults.removeObject(forKey: Self.accountKey)
        enabled = false
        issue = nil
        pending = []
        problems = [:]
        conflicts = []
        duplicates = [:]
        lastMark = [:]
        copies = [:]
        deferred = []
        checked = false
        keys = [:]
        refresh = false
        all = false
        guard value else { return }
        do {
            defaults.set(try storage.identity(), forKey: Self.accountKey)
            enabled = true
            request(book, refresh: true)
        } catch { issue = .unavailable }
    }

    func externalChange(_ reason: Int?, for book: Repertoire) {
        guard enabled else { return }
        if reason == NSUbiquitousKeyValueStoreAccountChange {
            setEnabled(false, for: book)
            issue = .wrongAccount
        } else if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            issue = .quota
        } else {
            request(book)
        }
    }

    func request(_ book: Repertoire, scoreID: UUID? = nil, refresh: Bool = false) {
        guard enabled else { return }
        if let scoreID { pending.insert(scoreID) } else { all = true }
        self.refresh = self.refresh || refresh
        guard !busy else { return }
        busy = true
        Task { [weak book] in
            defer { busy = false }
            guard let book else { return }
            while enabled && (all || !pending.isEmpty) {
                let scope = all ? nil : pending
                let shouldRefresh = self.refresh
                all = false
                self.refresh = false
                pending = []
                let pass = epoch
                do {
                    try checkAccount(pass)
                    if shouldRefresh { try storage.refresh() }
                    try await reconcile(book, only: scope, pass: pass)
                    guard epoch == pass else { continue }
                    issue = problems.values.first
                    checked = true
                } catch TurnSyncError.wrongAccount {
                    guard epoch == pass else { continue }
                    setEnabled(false, for: book)
                    issue = .wrongAccount
                } catch {
                    if epoch == pass { issue = error as? TurnSyncError ?? .unavailable }
                }
            }
        }
    }

    private func checkAccount(_ pass: Int) throws {
        guard enabled, pass == epoch else { throw CancellationError() }
        guard let known = defaults.data(forKey: Self.accountKey),
              try known == storage.identity() else { throw TurnSyncError.wrongAccount }
    }

    private func reconcile(_ book: Repertoire, only ids: Set<UUID>?, pass: Int) async throws {
        // A tab brings its own times. There are no marks to share.
        let scores = book.scores.filter { $0.tab == nil }
        let current = Set(scores.map(\.id))
        keys = keys.filter { current.contains($0.key) }
        problems = problems.filter { current.contains($0.key) }
        conflicts.formIntersection(current)
        deferred.formIntersection(current)
        for score in scores where keys[score.id] == nil {
            guard epoch == pass else { return }
            do { keys[score.id] = try await ScoreLibrary.shared.turnKey(for: score) }
            catch { problems[score.id] = .invalid }
        }
        let groups = Dictionary(grouping: keys, by: \.value).mapValues { $0.map(\.key) }
        let ambiguous = groups.filter { $0.value.count > 1 }
        if !ambiguous.isEmpty {
            var marks = [UUID: Double]()
            for score in scores where keys[score.id].map({ ambiguous[$0] != nil }) == true {
                guard pass == epoch else { return }
                if let saved = try? await ScoreLibrary.shared.currentTurns(for: score), saved.recorded {
                    marks[score.id] = saved.rows?.times.values.max() ?? saved.rows?.guide?.firstEnd ?? saved.cues.last
                }
            }
            guard pass == epoch else { return }
            lastMark = marks
        } else if !lastMark.isEmpty { lastMark = [:] }
        if duplicates != ambiguous { duplicates = ambiguous }
        for score in scores where ids?.contains(score.id) ?? true {
            guard epoch == pass else { return }
            let id = score.id
            guard let key = keys[id] else { continue }
            guard groups[key]?.count == 1 else { problems[id] = .inconsistent; continue }
            guard book.scores.contains(score) else { continue }
            problems[id] = nil
            conflicts.remove(id)
            deferred.remove(id)
            do {
                try await exchange(score, key: key, book: book, pass: pass)
            } catch TurnSyncError.wrongAccount { throw TurnSyncError.wrongAccount }
            catch TurnSyncError.changed { keys[id] = nil; deferred.insert(id) }
            catch ScoreTimingError.changed { deferred.insert(id) }
            catch { problems[id] = error as? TurnSyncError ?? .invalid }
        }
        if ids == nil {
            try checkAccount(pass)
            let originals = keys.filter { $0.value.variant == nil && groups[$0.value]?.count == 1 }
            let byDigest = Dictionary(uniqueKeysWithValues: originals.map { ($0.value.digest, $0.key) })
            var available = [TurnKey: UUID]()
            for name in storage.contents.keys {
                guard let key = TurnKey(name: name), key.variant != nil, groups[key] == nil,
                      let source = byDigest[key.digest], let data = try? storage.read(key),
                      let remote = try? await ScoreLibrary.shared.decodedTurns(data, for: key),
                      remote.timing.recorded else { continue }
                available[key] = source
            }
            if epoch == pass { copies = available }
        }
    }

    private func exchange(_ score: SavedScore, key: TurnKey, book: Repertoire, pass: Int) async throws {
        let library = ScoreLibrary.shared
        let local = try await library.currentTurns(for: score)
        try checkAccount(pass)
        let before = try storage.read(key)
        var shared: SharedTurns?
        if let before { shared = try await library.decodedTurns(before, for: key) }
        try checkAccount(pass)
        guard book.scores.contains(score) else { return }
        switch TurnSyncDecision.compare(local: local, remote: shared?.timing) {
        case .unchanged:
            break
        case .send:
            guard let local else { return }
            let bytes = try await library.packet(for: score, matching: local.revision, expected: key)
            try checkAccount(pass)
            guard book.scores.contains(score) else { return }
            try storage.write(bytes, for: key, replacing: before)
        case .receive:
            guard let shared, try storage.read(key) == before else { throw TurnSyncError.changed }
            guard book.acceptsTurns(for: score) else { deferred.insert(score.id); return }
            let updated = try await library.receive(shared, for: score, replacing: local?.revision)
            await book.receivedTurns(updated, replacing: score)
        case .conflict:
            conflicts.insert(score.id)
        }
    }

    func useAsOriginal(_ id: UUID, book: Repertoire) async {
        guard enabled, !busy, !book.loading, book.editor == nil, let key = keys[id],
              let group = duplicates[key], group.contains(id) else { return }
        let pass = epoch
        busy = true
        defer { busy = false; request(book) }
        do {
            for score in book.scores where group.contains(score.id) && score.id != id {
                try checkAccount(pass)
                let updated = try await ScoreLibrary.shared.distinguishCopy(score, sharing: key)
                book.updatedCopyIdentity(updated)
                keys[score.id] = nil
            }
        } catch { issue = error as? TurnSyncError ?? .invalid }
    }

    func downloadCopies(for book: Repertoire) async {
        guard enabled, !busy, !book.loading else { return }
        let pass = epoch
        busy = true
        defer { busy = false; request(book) }
        for (key, id) in copies {
            guard let source = book.scores.first(where: { $0.id == id }) else { continue }
            do {
                try checkAccount(pass)
                guard let bytes = try storage.read(key) else { continue }
                let copy = try await ScoreLibrary.shared.downloadCopy(bytes, key: key, from: source)
                await book.addSyncedCopy(copy)
            } catch { problems[id] = error as? TurnSyncError ?? .invalid }
        }
    }

    func keepBoth(_ score: SavedScore, book: Repertoire) async {
        guard enabled, !busy, conflicts.contains(score.id), let key = keys[score.id],
              book.acceptsTurns(for: score) else { return }
        busy = true
        defer { busy = false; request(book) }
        do {
            try checkAccount(epoch)
            guard let bytes = try storage.read(key) else { return }
            let writer = TurnHistory.writer(for: score.id, on: UIDevice.current.identifierForVendor)
            let copy = try await ScoreLibrary.shared.resolveConflict(bytes, key: key, for: score, writer: writer)
            if let copy { await book.addSyncedCopy(copy) }
            await book.receivedTurns(score, replacing: score)
        } catch { problems[score.id] = error as? TurnSyncError ?? .invalid }
    }
}
