import Foundation

/// Bounded persistence for tap-sync projects, namespaced by `TrackIdentity`.
public struct TapSyncProjectStore: @unchecked Sendable {
    public static let defaultKey = "app.lyrinotch.tapSyncProjects.v1"

    private let defaults: UserDefaults
    private let key: String
    private let maximumEntries: Int
    private let cache = Cache()

    // Different UserDefaults objects can address the same suite. Serialize the
    // read/modify/write decision across instances, without holding this lock
    // while the worker encodes a project. A new reader or a stale instance
    // joins previous writes once before loading its own small index.
    private final class Coordinator: @unchecked Sendable {
        let lock = NSLock()
        let writer = DispatchQueue(label: "app.lyrinotch.tap-sync.writer", qos: .utility)
        var revision: UInt64 = 0
    }

    private static let coordinator = Coordinator()
    private typealias Index = [String: Date]
    private var indexKey: String { "\(key).v2.index" }
    private var projectPrefix: String { "\(key).v2.project." }

    private final class Cache {
        // Protected by coordinator.lock. Only retain the last active document,
        // even if the on-disk library contains hundreds of large undo histories.
        var revision: UInt64?
        var index: Index = [:]
        var legacyKeys = Set<String>()
        var hot: TapSyncProject?

        // The worker takes this lock only to detach a batch. It never takes
        // coordinator.lock, so a cold reader can safely wait for the writer.
        let pendingLock = NSLock()
        var pending: Batch?
    }

    private struct Batch {
        var updates: [String: TapSyncProject] = [:]
        var removals = Set<String>()
        var index: Index = [:]
    }

    public init(
        defaults: UserDefaults = .standard,
        key: String = TapSyncProjectStore.defaultKey,
        maximumEntries: Int = 100
    ) {
        self.defaults = defaults
        self.key = key
        self.maximumEntries = max(1, maximumEntries)
    }

    public static func ephemeral() -> TapSyncProjectStore {
        let suite = "lyrinotch.tap-sync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return TapSyncProjectStore(defaults: defaults, key: "tap-sync")
    }

    /// Creates a replacement project that is immediately available to readers.
    @discardableResult
    public func prepare(
        for track: Track,
        source: MusicPlayerSource? = nil,
        lyrics: LyricsSnapshot,
        updatedAt: Date = Date()
    ) throws -> TapSyncProject {
        let project = try TapSyncProject(
            track: track,
            source: source,
            lyrics: lyrics,
            updatedAt: updatedAt
        )
        set(project)
        return project
    }

    /// Latest project for a track. Intended for explicit “resume editing”.
    /// Use the matching overload before applying a project automatically.
    public func latest(
        for track: Track,
        source: MusicPlayerSource? = nil
    ) -> TapSyncProject? {
        latest(forTrackKey: TrackIdentity(track: track, source: source).storageKey)
    }

    public func latest(forTrackKey trackKey: String) -> TapSyncProject? {
        withIndex {
            if let hot = cache.hot, hot.trackKey == trackKey { return hot }
            if cache.index[trackKey] != nil {
                guard let current = read(trackKey), current.trackKey == trackKey else { return nil }
                cache.hot = current
                return current
            }

            guard !cache.legacyKeys.isEmpty,
                  let identity = TrackIdentity(storageKey: trackKey),
                  let legacyKey = cache.legacyKeys.sorted().first(where: identity.matchesLegacyStorageKey),
                  var legacy = read(legacyKey),
                  legacy.trackKey == legacyKey || legacy.trackKey == trackKey
            else { return nil }

            // Only the first concrete player identity may claim a legacy key.
            legacy.migrateTrackKey(to: trackKey)
            replace(legacy, removing: [legacyKey])
            return legacy
        }
    }

    /// Returns a project only when the current lyrics are its original input or
    /// generated/pinned output from the same base lyrics (including a stale
    /// revision saved before the latest edit). A provider/fingerprint change
    /// cannot silently inherit old anchors.
    public func project(
        for track: Track,
        source: MusicPlayerSource? = nil,
        matching lyrics: LyricsSnapshot
    ) -> TapSyncProject? {
        guard let project = latest(for: track, source: source),
              project.matches(lyrics: lyrics, duration: track.duration)
        else { return nil }
        return project
    }

    public func project(
        for track: Track,
        source: MusicPlayerSource? = nil,
        lyricsFingerprint: String
    ) -> TapSyncProject? {
        guard let project = latest(for: track, source: source),
              project.baseLyricsFingerprint == lyricsFingerprint
        else { return nil }
        return project
    }

    /// Persists the full editing state, including replace-aware undo history.
    /// A new base fingerprint replaces (invalidates) the old project for the
    /// same concrete track, but never affects another player namespace.
    public func set(_ project: TapSyncProject) {
        // Reject non-JSON numbers before replacing a valid draft or choosing an
        // eviction victim. The project already validates anchors and timed rows.
        let lyrics = project.baseLyrics
        guard project.updatedAt.timeIntervalSinceReferenceDate.isFinite,
              lyrics.matchedTrack?.duration?.isFinite != false,
              lyrics.availability != .plain || lyrics.lines.allSatisfy({ $0.time.isFinite })
        else { return }
        withIndex {
            replace(project, removing: legacyKeys(matching: project.trackKey))
        }
    }

    public func remove(
        for track: Track,
        source: MusicPlayerSource? = nil
    ) {
        remove(forTrackKey: TrackIdentity(track: track, source: source).storageKey)
    }

    public func remove(forTrackKey trackKey: String) {
        withIndex {
            var removals = legacyKeys(matching: trackKey)
            if cache.index[trackKey] != nil { removals.insert(trackKey) }
            if !removals.isEmpty { replace(nil, removing: removals) }
        }
    }

    public func clearAll() {
        Self.coordinator.lock.withLock {
            // A destructive clear is a barrier. Include orphaned projects from
            // an interrupted migration, even when the index itself is damaged.
            flush()
            let prefix = projectPrefix
            for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(prefix) {
                defaults.removeObject(forKey: name)
            }
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: indexKey)
            cache.hot = nil
            cache.index = [:]
            cache.legacyKeys = []
            markChanged()
        }
    }

    /// Finish pending encodes and hand the latest values to UserDefaults before
    /// normal application termination. No timers or unstructured tasks remain.
    public func flush() {
        Self.coordinator.writer.sync {}
    }

    private func withIndex<T>(_ body: () -> T) -> T {
        Self.coordinator.lock.withLock {
            if cache.revision != Self.coordinator.revision {
                flush()
                cache.hot = nil
                cache.index = loadIndex()
                cache.legacyKeys = Set(cache.index.keys.filter { $0.hasPrefix("id:") || $0.hasPrefix("meta:") })
                cache.revision = Self.coordinator.revision
            }
            return body()
        }
    }

    private func markChanged() {
        Self.coordinator.revision &+= 1
        cache.revision = Self.coordinator.revision
    }

    private func legacyKeys(matching trackKey: String) -> Set<String> {
        guard !cache.legacyKeys.isEmpty, let identity = TrackIdentity(storageKey: trackKey) else { return [] }
        return cache.legacyKeys.filter(identity.matchesLegacyStorageKey)
    }

    private func read(_ trackKey: String) -> TapSyncProject? {
        // A different track may still be in flight. Never decode the previous
        // revision from defaults while its replacement is queued.
        flush()
        guard let data = defaults.data(forKey: projectPrefix + trackKey) else { return nil }
        return try? JSONDecoder().decode(TapSyncProject.self, from: data)
    }

    private func replace(_ project: TapSyncProject?, removing keys: Set<String>) {
        var removals = keys
        for key in keys { cache.index[key] = nil }
        cache.legacyKeys.subtract(keys)
        if let project {
            cache.hot = project
            cache.index[project.trackKey] = project.updatedAt
            if cache.index.count > maximumEntries {
                let overflow = cache.index.count - maximumEntries
                let oldest = cache.index.sorted {
                    $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
                }.prefix(overflow)
                for (key, _) in oldest {
                    cache.index[key] = nil
                    cache.legacyKeys.remove(key)
                    removals.insert(key)
                }
            }
        }
        if let hot = cache.hot, removals.contains(hot.trackKey) { cache.hot = nil }
        markChanged()

        // A burst of taps, replacements and undos only needs one outstanding
        // snapshot per track. The last mutation wins, including deletion.
        let schedule = cache.pendingLock.withLock {
            let idle = cache.pending == nil
            if idle { cache.pending = Batch() }
            if let project {
                cache.pending?.updates[project.trackKey] = project
                cache.pending?.removals.remove(project.trackKey)
            }
            for key in removals {
                cache.pending?.updates[key] = nil
                cache.pending?.removals.insert(key)
            }
            cache.pending?.index = cache.index
            return idle
        }
        if schedule {
            Self.coordinator.writer.async { persistPending() }
        }
    }

    private func persistPending() {
        let batch = cache.pendingLock.withLock {
            defer { cache.pending = nil }
            return cache.pending
        }
        guard let batch else { return }
        let encoder = JSONEncoder()
        for (trackKey, project) in batch.updates {
            guard let data = try? encoder.encode(project) else { continue }
            defaults.set(data, forKey: projectPrefix + trackKey)
        }
        guard let index = try? encoder.encode(batch.index) else { return }
        defaults.set(index, forKey: indexKey)
        for trackKey in batch.removals {
            defaults.removeObject(forKey: projectPrefix + trackKey)
        }
    }

    private func loadIndex() -> Index {
        if let data = defaults.data(forKey: indexKey) {
            if let index = try? JSONDecoder().decode(Index.self, from: data) { return index }
            return recoverIndex()
        }

        // Split the v1 JSON dictionary only once. Defer full fingerprint and
        // undo validation to read(), independently for each requested project.
        guard let data = defaults.data(forKey: key),
              let records = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return recoverIndex() }
        var migrated: Index = [:]
        for (trackKey, raw) in records {
            guard let fields = raw as? [String: Any],
                  let date = fields["updatedAt"] as? Double, date.isFinite,
                  let bytes = try? JSONSerialization.data(withJSONObject: fields)
            else { continue }
            defaults.set(bytes, forKey: projectPrefix + trackKey)
            migrated[trackKey] = Date(timeIntervalSinceReferenceDate: date)
        }
        // Publish the index last. If interrupted before this point the entire
        // migration can be replayed from the original dictionary.
        if let index = try? JSONEncoder().encode(migrated) {
            defaults.set(index, forKey: indexKey)
            defaults.removeObject(forKey: key)
        }
        return migrated
    }

    /// Recover both missing and malformed metadata without trusting mismatched keys.
    private func recoverIndex() -> Index {
        let prefix = projectPrefix
        var recovered: Index = [:]
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix(prefix) {
            guard let data = value as? Data,
                  let project = try? JSONDecoder().decode(TapSyncProject.self, from: data),
                  name == prefix + project.trackKey
            else { continue }
            recovered[project.trackKey] = project.updatedAt
        }
        if !recovered.isEmpty, let index = try? JSONEncoder().encode(recovered) {
            defaults.set(index, forKey: indexKey)
        }
        return recovered
    }
}
