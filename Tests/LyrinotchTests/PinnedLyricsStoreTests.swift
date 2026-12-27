import Foundation
import XCTest
@testable import LyrinotchCore

final class PinnedLyricsStoreTests: XCTestCase {
    private let key = "pins"
    private var indexKey: String { "\(key).v2.index" }
    private var prefix: String { "\(key).v2.entry." }

    func testHotReadsAndRepeatedEditsOnlyTouchTheActiveSong() throws {
        try withStore { defaults, writer in
            let first = track("first")
            let second = track("second")
            let firstKey = prefix + TrackIdentity(track: first).storageKey
            writer.set(lyrics("a"), for: first)
            writer.set(lyrics("b"), for: second)

            defaults.resetLog()
            let reader = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertEqual(reader.snapshot(for: first), lyrics("a"))
            XCTAssertEqual(Set(defaults.reads.filter { $0.hasPrefix(prefix) }), [firstKey])
            XCTAssertFalse(defaults.reads.contains("*"))

            defaults.resetLog()
            let missing = track("missing")
            for _ in 0..<30 {
                XCTAssertEqual(reader.snapshot(for: first), lyrics("a"))
                XCTAssertNil(reader.snapshot(for: missing))
            }
            XCTAssertTrue(defaults.reads.isEmpty)
            XCTAssertTrue(defaults.writes.isEmpty)

            reader.set(lyrics("edit"), for: first)
            XCTAssertEqual(Set(defaults.writes), [firstKey, indexKey])
            defaults.resetLog()
            reader.set(lyrics("latest"), for: first)
            XCTAssertEqual(reader.snapshot(for: first), lyrics("latest"))
            XCTAssertTrue(defaults.reads.isEmpty)
            XCTAssertEqual(defaults.writes, [firstKey])
            XCTAssertEqual(writer.snapshot(for: first), lyrics("latest"))
            XCTAssertEqual(writer.snapshot(for: second), lyrics("b"))
        }
    }

    func testTwoOpenStoresSeeEachOthersChangesWithoutMixingPlayers() throws {
        let suite = "lyrinotch.pins.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = PinnedLyricsStore(defaults: defaults)
        let second = PinnedLyricsStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let song = track("same-id")
        XCTAssertNil(second.snapshot(for: song, source: .spotify))
        first.set(lyrics("one"), for: song, source: .spotify)
        XCTAssertEqual(second.snapshot(for: song, source: .spotify), lyrics("one"))
        second.set(lyrics("two"), for: song, source: .appleMusic)
        XCTAssertEqual(first.snapshot(for: song, source: .appleMusic), lyrics("two"))
        second.set(lyrics("edit"), for: song, source: .spotify)
        XCTAssertEqual(first.snapshot(for: song, source: .spotify), lyrics("edit"))
        first.remove(for: song, source: .spotify)
        XCTAssertNil(second.snapshot(for: song, source: .spotify))
        XCTAssertEqual(second.snapshot(for: song, source: .appleMusic), lyrics("two"))
        first.clearAll()
        XCTAssertNil(second.snapshot(for: song, source: .appleMusic))
    }

    func testLegacyMetadataClaimKeepsItsAgeAndIsolatesCorruptSibling() throws {
        try withStore(maximumEntries: 2) { defaults, store in
            let older = track(nil)
            let newer = track("newer")
            let newerKey = TrackIdentity(track: newer).storageKey
            let legacyKey = "meta:  Artist | SONG |121"
            let pins = [
                legacyKey: LegacyPin(snapshot: lyrics("older"), updatedAt: Date(timeIntervalSince1970: 1)),
                newerKey: LegacyPin(snapshot: lyrics("newer"), updatedAt: Date(timeIntervalSince1970: 2))
            ]
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(pins)) as? [String: Any])
            json["id:corrupt"] = ["snapshot": "broken", "updatedAt": 3]
            defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: key)

            XCTAssertEqual(store.snapshot(for: older, source: .spotify), lyrics("older"))
            XCTAssertNil(defaults.data(forKey: key))
            XCTAssertNil(defaults.data(forKey: prefix + legacyKey))
            XCTAssertNil(store.snapshot(for: older, source: .appleMusic))
            XCTAssertNil(store.snapshot(for: track("corrupt")))
            XCTAssertEqual(store.snapshot(for: newer), lyrics("newer"))
            store.set(lyrics("latest"), for: track("latest"))
            let reopened = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertNil(reopened.snapshot(for: older, source: .spotify))
            XCTAssertEqual(reopened.snapshot(for: newer), lyrics("newer"))
            XCTAssertEqual(reopened.snapshot(for: track("latest")), lyrics("latest"))
        }
    }

    func testRemovingAndReplacingUnclaimedLegacyPinsRetiresAllAliases() throws {
        try withStore { defaults, store in
            let old = LegacyPin(snapshot: lyrics("old"), updatedAt: Date())
            let pins = ["id:change": old, "id: change ": old, "id:remove": old]
            defaults.set(try JSONEncoder().encode(pins), forKey: key)
            store.remove(for: track("remove"), source: .spotify)
            store.set(lyrics("edited"), for: track("change"), source: .spotify)
            let reopened = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertNil(reopened.snapshot(for: track("remove"), source: .appleMusic))
            XCTAssertNil(reopened.snapshot(for: track("change"), source: .appleMusic))
            XCTAssertEqual(reopened.snapshot(for: track("change"), source: .spotify), lyrics("edited"))
            for oldKey in pins.keys { XCTAssertNil(defaults.data(forKey: prefix + oldKey)) }
        }
    }

    func testDefaultLimitEvictsTheLeastRecentlyUpdatedPinOnDisk() throws {
        try withStore { defaults, _ in
            let store = PinnedLyricsStore(defaults: defaults, key: key)
            for id in 0..<100 { store.set(lyrics("saved"), for: track(String(id))) }
            store.set(lyrics("renewed"), for: track("0"))
            XCTAssertNotNil(store.snapshot(for: track("1")))
            store.set(lyrics("latest"), for: track("100"))
            let reopened = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertEqual(reopened.snapshot(for: track("0")), lyrics("renewed"))
            XCTAssertNil(reopened.snapshot(for: track("1")))
            XCTAssertEqual(reopened.snapshot(for: track("100")), lyrics("latest"))
            XCTAssertEqual(defaults.stringArray(forKey: indexKey)?.count, 100)
            XCTAssertEqual(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }.count, 100)
        }
    }

    func testCoexistingFormatsMergeTheNewestValidPinForEachTrack() throws {
        try withStore { defaults, store in
            let keep = track("keep")
            let replace = track("replace")
            let extra = track("extra")
            store.set(lyrics("current"), for: keep)
            store.set(lyrics("superseded"), for: replace)
            let pins = [
                TrackIdentity(track: keep).storageKey: LegacyPin(snapshot: lyrics("stale"), updatedAt: .distantPast),
                TrackIdentity(track: replace).storageKey: LegacyPin(snapshot: lyrics("newer"), updatedAt: .distantFuture),
                TrackIdentity(track: extra).storageKey: LegacyPin(snapshot: lyrics("only copy"), updatedAt: Date())
            ]
            defaults.set(try JSONEncoder().encode(pins), forKey: key)
            let reopened = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertEqual(reopened.snapshot(for: keep), lyrics("current"))
            XCTAssertEqual(reopened.snapshot(for: replace), lyrics("newer"))
            XCTAssertEqual(reopened.snapshot(for: extra), lyrics("only copy"))
            XCTAssertEqual(store.snapshot(for: replace), lyrics("newer"))
            XCTAssertNil(defaults.data(forKey: key))

            let damaged = Data([0xff])
            defaults.set(damaged, forKey: key)
            XCTAssertEqual(PinnedLyricsStore(defaults: defaults, key: key).snapshot(for: extra), lyrics("only copy"))
            XCTAssertEqual(defaults.data(forKey: key), damaged)
        }
    }

    func testInterruptedInsertionRecoveryTrimsOldestEntryBeforePublishingIndex() throws {
        try withStore { defaults, _ in
            let old = track("old")
            let latest = track("latest")
            let pins = [
                TrackIdentity(track: old).storageKey: LegacyPin(snapshot: lyrics("old"), updatedAt: .distantPast),
                TrackIdentity(track: latest).storageKey: LegacyPin(snapshot: lyrics("latest"), updatedAt: Date())
            ]
            defaults.set(try JSONEncoder().encode(pins), forKey: key)
            let initial = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertEqual(initial.snapshot(for: old), lyrics("old"))
            defaults.removeObject(forKey: indexKey)
            let recovered = PinnedLyricsStore(defaults: defaults, key: key, maximumEntries: 1)
            XCTAssertNil(recovered.snapshot(for: old))
            XCTAssertNil(initial.snapshot(for: old))
            XCTAssertEqual(recovered.snapshot(for: latest), lyrics("latest"))
            XCTAssertEqual(defaults.stringArray(forKey: indexKey), [TrackIdentity(track: latest).storageKey])
            XCTAssertNil(defaults.data(forKey: prefix + TrackIdentity(track: old).storageKey))
        }
    }

    func testEncodingFailureCannotReplaceOrEvictAValidPin() throws {
        try withStore(maximumEntries: 1) { defaults, store in
            let saved = track("saved")
            store.set(lyrics("valid"), for: saved)
            let invalid = LyricsSnapshot(availability: .synced, lines: [LyricLine(time: .nan, text: "invalid")])
            defaults.resetLog()
            store.set(invalid, for: saved)
            store.set(invalid, for: track("another"))
            XCTAssertTrue(defaults.writes.isEmpty)
            XCTAssertEqual(store.snapshot(for: saved), lyrics("valid"))
            XCTAssertNil(store.snapshot(for: track("another")))
            XCTAssertEqual(PinnedLyricsStore(defaults: defaults, key: key).snapshot(for: saved), lyrics("valid"))
        }
    }

    func testIndexRecoveryRejectsDamagedAndMismatchedEntries() throws {
        try withStore { defaults, store in
            let saved = track("saved")
            let corrupt = track("corrupt")
            let wrong = track("wrong")
            store.set(lyrics("saved"), for: saved)
            store.set(lyrics("broken"), for: corrupt)
            store.set(lyrics("wrong"), for: wrong)
            let validData = try XCTUnwrap(defaults.data(forKey: prefix + TrackIdentity(track: saved).storageKey))
            defaults.set(Data([0xff]), forKey: prefix + TrackIdentity(track: corrupt).storageKey)
            defaults.set(validData, forKey: prefix + TrackIdentity(track: wrong).storageKey)
            defaults.set(Data([0xff]), forKey: indexKey)
            let reader = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertNil(reader.snapshot(for: wrong))
            XCTAssertNil(reader.snapshot(for: corrupt))
            XCTAssertEqual(reader.snapshot(for: saved), lyrics("saved"))
            reader.set(lyrics("added"), for: track("another"))
            reader.remove(for: saved)
            defaults.removeObject(forKey: indexKey)
            let recovered = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertNil(recovered.snapshot(for: saved))
            XCTAssertEqual(recovered.snapshot(for: track("another")), lyrics("added"))
        }
    }

    func testClearRemovesOrphansAndLegacyDataWithoutTouchingOtherSettings() throws {
        try withStore { defaults, store in
            let saved = track("saved")
            store.set(lyrics("saved"), for: saved)
            let reader = PinnedLyricsStore(defaults: defaults, key: key)
            XCTAssertNotNil(reader.snapshot(for: saved))
            let old = LegacyPin(snapshot: lyrics("stale"), updatedAt: Date())
            defaults.set(try JSONEncoder().encode(["id:old": old]), forKey: key)
            defaults.set(Data([0xff]), forKey: prefix + "orphan")
            defaults.set("keep", forKey: "unrelated")
            store.clearAll()
            XCTAssertNil(reader.snapshot(for: saved))
            XCTAssertNil(reader.snapshot(for: track("old")))
            XCTAssertEqual(defaults.string(forKey: "unrelated"), "keep")
            XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(key) })
        }
    }

    private func withStore(
        maximumEntries: Int = 100,
        _ body: (RecordingPinDefaults, PinnedLyricsStore) throws -> Void
    ) throws {
        let suite = "lyrinotch.pins.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(RecordingPinDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults, PinnedLyricsStore(defaults: defaults, key: key, maximumEntries: maximumEntries))
    }

    private func lyrics(_ text: String) -> LyricsSnapshot {
        LyricsSnapshot(availability: .plain, plainLines: [text])
    }

    private func track(_ id: String?) -> Track {
        Track(id: id, name: "Song", artist: "Artist", album: "Album", duration: 120, position: 0, isPlaying: true)
    }

    private struct LegacyPin: Encodable {
        let snapshot: LyricsSnapshot
        let updatedAt: Date
    }
}

/// Measure synchronous defaults accesses without timing assumptions.
private final class RecordingPinDefaults: UserDefaults, @unchecked Sendable {
    private(set) var reads: [String] = []
    private(set) var writes: [String] = []

    func resetLog() {
        reads.removeAll()
        writes.removeAll()
    }

    override func data(forKey defaultName: String) -> Data? {
        reads.append(defaultName)
        return super.data(forKey: defaultName)
    }

    override func stringArray(forKey defaultName: String) -> [String]? {
        reads.append(defaultName)
        return super.stringArray(forKey: defaultName)
    }

    override func dictionaryRepresentation() -> [String: Any] {
        reads.append("*")
        return super.dictionaryRepresentation()
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        writes.append(defaultName)
        super.set(value, forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        writes.append(defaultName)
        super.removeObject(forKey: defaultName)
    }
}
