import CryptoKit
import Foundation

/// Keep the system store behind a small interface. Tests never use a personal account.
@MainActor
protocol TurnStorage: AnyObject {
    func identity() throws -> Data
    func refresh() throws
    var contents: [String: Any] { get }
    func value(for key: String) -> Any?
    func set(_ data: Data, for key: String)
}

extension TurnStorage {
    func read(_ key: TurnKey) throws -> Data? {
        guard let item = value(for: key.name) else { return nil }
        guard let bytes = item as? Data else { throw TurnSyncError.invalid }
        return bytes
    }

    /// Compare again after leaving the main actor for encoding. Keep headroom for
    /// iCloud's encoding overhead and count *all* values, including unknown versions.
    func write(_ data: Data, for key: TurnKey, replacing old: Data?) throws {
        guard try read(key) == old else { throw TurnSyncError.changed }
        var proposed = contents
        proposed[key.name] = data
        guard proposed.count <= 1024,
              try PropertyListSerialization.data(fromPropertyList: proposed, format: .binary,
                                                   options: 0).count <= SharedTurns.maxValue
        else { throw TurnSyncError.quota }
        set(data, for: key.name)
    }
}

@MainActor
final class CloudTurnStore: TurnStorage {
    private var store: NSUbiquitousKeyValueStore { .default }
    private var verified: (token: any NSObjectProtocol, id: Data)?

    func identity() throws -> Data {
        guard let token = FileManager.default.ubiquityIdentityToken else { throw TurnSyncError.unavailable }
        if let verified, token.isEqual(verified.token) { return verified.id }
        // Keep only a local fingerprint. A different account must opt in again.
        let archived = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false)
        let id = Data(SHA256.hash(data: archived))
        verified = (token, id)
        return id
    }

    func refresh() throws {
        guard store.synchronize() else { throw TurnSyncError.unavailable }
    }

    var contents: [String: Any] { store.dictionaryRepresentation }
    func value(for key: String) -> Any? { store.object(forKey: key) }
    func set(_ data: Data, for key: String) { store.set(data, forKey: key) }
}

#if DEBUG && targetEnvironment(simulator)
/// Two isolated simulator libraries can share a test-only backing store across launches.
@MainActor
final class SimulatorTurnStore: TurnStorage {
    private let suite: UserDefaults
    private let id: UUID
    init(_ id: UUID) {
        self.id = id
        suite = UserDefaults(suiteName: "test-turns." + id.uuidString)!
    }
    func identity() -> Data { Data(id.uuidString.utf8) }
    func refresh() {}
    var contents: [String: Any] { suite.dictionary(forKey: "packets") ?? [:] }
    func value(for key: String) -> Any? { contents[key] }
    func set(_ data: Data, for key: String) {
        var items = contents
        items[key] = data
        suite.set(items, forKey: "packets")
    }
}
#endif
