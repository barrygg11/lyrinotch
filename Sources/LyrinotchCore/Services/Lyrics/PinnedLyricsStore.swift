import Foundation

/// Persists lyrics explicitly chosen from manual search, keyed by track identity.
public struct PinnedLyricsStore: @unchecked Sendable {
    public static let defaultKey = "app.lyrinotch.pinnedLyrics.v1"

    private struct Entry: Codable {
        let trackKey: String
        let snapshot: LyricsSnapshot
        let updatedAt: Date
    }

    // Decode the old dictionary one value at a time. A damaged song must
    // not prevent the other pins from being migrated.
    private struct LegacyEntry: Decodable {
        struct Value: Decodable {
            let snapshot: LyricsSnapshot
            let updatedAt: Date
        }

        let value: Value?

        init(from decoder: Decoder) {
            value = try? Value(from: decoder)
        }
    }

    // UserDefaults instances can share a suite. Serialize mutations and
    // invalidate other readers without querying defaults on every poll.
    private final class Coordinator: @unchecked Sendable {
        let lock = NSLock()
        var revision: UInt64 = 0
    }

    private static let coordinator = Coordinator()

    private final class Cache {
        var revision: UInt64?
        var hot: Entry?
        var keys = Set<String>()
        var legacyKeys = Set<String>()
        // Oldest first. A sequence of edits to the newest pin only has to
        // replace that entry, even when the library is full.
        var order: [String] = [] {
            didSet {
                keys = Set(order)
                legacyKeys = keys.filter { $0.hasPrefix("id:") || $0.hasPrefix("meta:") }
            }
        }
    }

    private let defaults: UserDefaults
    private let key: String
    private let maximumEntries: Int
    private let cache = Cache()
    private var indexKey: String { "\(key).v2.index" }
    private var entryPrefix: String { "\(key).v2.entry." }

    public init(
        defaults: UserDefaults = .standard,
        key: String = PinnedLyricsStore.defaultKey,
        maximumEntries: Int = 100
    ) {
        self.defaults = defaults
        self.key = key
        self.maximumEntries = max(1, maximumEntries)
    }

    public static func ephemeral() -> PinnedLyricsStore {
        let suite = "lyrinotch.pinned.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return PinnedLyricsStore(defaults: defaults, key: "pinned")
    }

    public func snapshot(
        for track: Track,
        source: MusicPlayerSource? = nil
    ) -> LyricsSnapshot? {
        let identity = TrackIdentity(track: track, source: source)
        let trackKey = identity.storageKey
        return withIndex {
            if let hot = cache.hot, hot.trackKey == trackKey { return hot.snapshot }
            if cache.keys.contains(trackKey) {
                guard let data = defaults.data(forKey: entryPrefix + trackKey),
                      let entry = decode(data, for: trackKey)
                else { return nil }
                cache.hot = entry
                return entry.snapshot
            }

            guard !cache.legacyKeys.isEmpty else { return nil }
            let exact = TrackIdentity.legacyStorageKey(for: track)
            let legacyKey = cache.legacyKeys.contains(exact)
                ? exact : cache.legacyKeys.filter(identity.matchesLegacyStorageKey).min()
            guard let legacyKey,
                  let data = defaults.data(forKey: entryPrefix + legacyKey),
                  let legacy = decode(data, for: legacyKey)
            else { return nil }

            // Claim the unnamespaced pin once without refreshing its age.
            let entry = Entry(trackKey: trackKey, snapshot: legacy.snapshot, updatedAt: legacy.updatedAt)
            persist(entry, removing: [legacyKey], migrating: legacyKey)
            return entry.snapshot
        }
    }

    public func set(
        _ snapshot: LyricsSnapshot,
        for track: Track,
        source: MusicPlayerSource? = nil
    ) {
        let identity = TrackIdentity(track: track, source: source)
        withIndex {
            let entry = Entry(trackKey: identity.storageKey, snapshot: snapshot, updatedAt: Date())
            persist(entry, removing: legacyKeys(for: identity, track: track))
        }
    }

    public func remove(
        for track: Track,
        source: MusicPlayerSource? = nil
    ) {
        let identity = TrackIdentity(track: track, source: source)
        withIndex {
            var removals = legacyKeys(for: identity, track: track)
            let trackKey = identity.storageKey
            if cache.keys.contains(trackKey) { removals.insert(trackKey) }
            if !removals.isEmpty { persist(nil, removing: removals) }
        }
    }

    public func clearAll() {
        Self.coordinator.lock.withLock {
            // Include orphaned entries from interrupted writes, even when
            // neither the index nor a particular song can still be decoded.
            defaults.removeObject(forKey: key)
            let prefix = entryPrefix
            for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(prefix) {
                defaults.removeObject(forKey: name)
            }
            defaults.removeObject(forKey: indexKey)
            cache.order = []
            cache.hot = nil
            markChanged()
        }
    }

    private func withIndex<T>(_ body: () -> T) -> T {
        Self.coordinator.lock.withLock {
            if cache.revision != Self.coordinator.revision {
                cache.hot = nil
                cache.order = loadOrder()
                cache.revision = Self.coordinator.revision
            }
            return body()
        }
    }

    private func markChanged() {
        Self.coordinator.revision &+= 1
        cache.revision = Self.coordinator.revision
    }

    private func legacyKeys(for identity: TrackIdentity, track: Track) -> Set<String> {
        guard !cache.legacyKeys.isEmpty else { return [] }
        let exact = TrackIdentity.legacyStorageKey(for: track)
        return cache.legacyKeys.filter { $0 == exact || identity.matchesLegacyStorageKey($0) }
    }

    private func decode(_ data: Data, for trackKey: String) -> Entry? {
        guard let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.trackKey == trackKey else { return nil }
        return entry
    }

    private func persist(_ entry: Entry?, removing keys: Set<String>, migrating legacyKey: String? = nil) {
        var order = cache.order
        if let entry {
            // Encoding must succeed before replacing a pin or evicting another.
            guard let data = try? JSONEncoder().encode(entry) else { return }
            if let legacyKey, let position = order.firstIndex(of: legacyKey) {
                order[position] = entry.trackKey
            } else if order.last != entry.trackKey {
                order.removeAll { $0 == entry.trackKey }
                order.append(entry.trackKey)
            }
            if !cache.keys.contains(entry.trackKey) {
                // An interrupted insertion must not leave a valid-looking
                // index that hides the newly written song.
                defaults.removeObject(forKey: indexKey)
            }
            defaults.set(data, forKey: entryPrefix + entry.trackKey)
            cache.hot = entry
        }
        if !keys.isEmpty { order.removeAll(where: keys.contains) }
        trimOverflow(from: &order)
        for trackKey in keys {
            defaults.removeObject(forKey: entryPrefix + trackKey)
        }
        if let hot = cache.hot, keys.contains(hot.trackKey) { cache.hot = nil }
        if order != cache.order {
            defaults.set(order, forKey: indexKey)
            cache.order = order
        }
        markChanged()
    }

    private func trimOverflow(from order: inout [String]) {
        let overflow = order.count - maximumEntries
        guard overflow > 0 else { return }
        for trackKey in order.prefix(overflow) {
            defaults.removeObject(forKey: entryPrefix + trackKey)
            if cache.hot?.trackKey == trackKey { cache.hot = nil }
        }
        order.removeFirst(overflow)
    }

    private func loadOrder() -> [String] {
        let legacy = defaults.data(forKey: key).flatMap {
            try? JSONDecoder().decode([String: LegacyEntry].self, from: $0)
        }?.compactMapValues(\.value) ?? [:]
        if legacy.isEmpty, let order = defaults.stringArray(forKey: indexKey),
           order.count <= maximumEntries, Set(order).count == order.count {
            return order
        }

        // Scan only for recovery or migration. Both formats may be present
        // after an interrupted upgrade or a pin written by an older version.
        let prefix = entryPrefix
        var dates: [String: Date] = [:]
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix(prefix) {
            let trackKey = String(name.dropFirst(prefix.count))
            guard let data = value as? Data, let entry = decode(data, for: trackKey) else { continue }
            dates[trackKey] = entry.updatedAt
        }
        if !legacy.isEmpty {
            let encoder = JSONEncoder()
            for (trackKey, pin) in legacy {
                if let current = dates[trackKey], current >= pin.updatedAt { continue }
                let entry = Entry(trackKey: trackKey, snapshot: pin.snapshot, updatedAt: pin.updatedAt)
                guard let data = try? encoder.encode(entry) else { continue }
                defaults.set(data, forKey: prefix + trackKey)
                dates[trackKey] = entry.updatedAt
            }
        }
        guard !dates.isEmpty else { return [] }
        var order = dates.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
        }.map(\.key)
        trimOverflow(from: &order)
        defaults.set(order, forKey: indexKey)
        if !legacy.isEmpty { defaults.removeObject(forKey: key) }
        markChanged()
        return order
    }
}
