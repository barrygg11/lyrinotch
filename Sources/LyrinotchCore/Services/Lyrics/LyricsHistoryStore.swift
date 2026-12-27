import Foundation

/// One recoverable version per player and song. Only explicit replacements
/// create history. Polling, previews and individual taps never write it.
public struct LyricsHistoryStore {
    public struct Version: Codable {
        public let snapshot: LyricsSnapshot
        public let project: TapSyncProject?

        public init(snapshot: LyricsSnapshot, project: TapSyncProject?) {
            self.snapshot = snapshot
            self.project = project
        }
    }

    private let defaults: UserDefaults
    private let key: String
    private let limit: Int

    init(defaults: UserDefaults, key: String = "app.lyrinotch.previousLyrics.v1", limit: Int = 100) {
        self.defaults = defaults
        self.key = key
        self.limit = max(1, limit)
    }

    private var order: [String] { defaults.stringArray(forKey: key) ?? [] }

    public func previous(for identity: TrackIdentity) -> Version? {
        let id = identity.storageKey
        guard order.contains(id), let data = defaults.data(forKey: key + "." + id),
              let version = try? JSONDecoder().decode(Version.self, from: data),
              version.project.map({ $0.trackKey == id }) ?? true else { return nil }
        return version
    }

    @discardableResult
    public func save(_ version: Version, for identity: TrackIdentity) -> Bool {
        let id = identity.storageKey
        guard version.project.map({ $0.trackKey == id }) ?? true,
              let data = try? JSONEncoder().encode(version) else { return false }
        var ids = order.filter { $0 != id }
        ids.append(id)
        defaults.set(data, forKey: key + "." + id)
        while ids.count > limit {
            defaults.removeObject(forKey: key + "." + ids.removeFirst())
        }
        defaults.set(ids, forKey: key)
        return true
    }

    public func clearAll() {
        // Also remove entries left behind by an interrupted index update.
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(key + ".") {
            defaults.removeObject(forKey: name)
        }
        defaults.removeObject(forKey: key)
    }
}
