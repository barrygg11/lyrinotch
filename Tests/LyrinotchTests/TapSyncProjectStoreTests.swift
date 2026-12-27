import Foundation
import XCTest
@testable import LyrinotchCore

final class TapSyncProjectStoreTests: XCTestCase {
    func testProjectAndUndoHistorySurviveStoreRecreation() throws {
        try withStore { defaults, key, store in
            let track = makeTrack(id: "persist")
            var project = try store.prepare(for: track, lyrics: lyrics("one", "two", "three"))
            try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 5)
            try project.recordOrReplaceAnchor(lineIndex: 2, playbackTime: 45)
            try project.recordOrReplaceAnchor(lineIndex: 2, playbackTime: 48)
            store.set(project)

            let reopened = TapSyncProjectStore(defaults: defaults, key: key)
            var loaded = try XCTUnwrap(reopened.latest(for: track))
            XCTAssertEqual(loaded.anchors[1].playbackTime, 48)
            XCTAssertTrue(loaded.undoLastEdit())
            XCTAssertEqual(loaded.anchors[1].playbackTime, 45)
        }
    }

    func testMatchingRejectsFingerprintMismatchAndAcceptsPinnedGeneratedOutput() throws {
        try withStore { _, _, store in
            let track = makeTrack(id: "fingerprint")
            let original = lyrics(["one", "two", "three"], source: "provider-a")
            var project = try store.prepare(for: track, lyrics: original)
            try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 4)
            try project.recordOrReplaceAnchor(lineIndex: 2, playbackTime: 44)
            store.set(project)

            XCTAssertNil(
                store.project(
                    for: track,
                    matching: lyrics(["one", "changed", "three"], source: "provider-a")
                )
            )
            XCTAssertNil(
                store.project(
                    for: track,
                    matching: lyrics(["one", "two", "three"], source: "provider-b")
                )
            )
            XCTAssertEqual(store.project(for: track, matching: original), project)

            let pinnedOutput = try project.syncedSnapshot()
            XCTAssertEqual(store.project(for: track, matching: pinnedOutput), project)
        }
    }

    func testPlainProjectSurvivesSmallOrMissingPlaybackDurationRefresh() throws {
        try withStore { _, _, store in
            let originalTrack = makeTrack(id: "duration-refresh")
            let originalLyrics = lyrics("one", "two", "three")
            var project = try store.prepare(for: originalTrack, lyrics: originalLyrics)
            try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 5)
            store.set(project)

            var driftedTrack = originalTrack
            driftedTrack.duration = 120.04
            var temporarilyMissingDuration = originalTrack
            temporarilyMissingDuration.duration = nil

            XCTAssertEqual(
                store.project(for: driftedTrack, matching: originalLyrics)?.anchors,
                project.anchors
            )
            XCTAssertEqual(
                store.project(for: temporarilyMissingDuration, matching: originalLyrics)?.anchors,
                project.anchors
            )
        }
    }

    func testPreparingNewFingerprintInvalidatesOldProjectForSameTrack() throws {
        try withStore { _, _, store in
            let track = makeTrack(id: "replacement")
            let oldProject = try store.prepare(
                for: track,
                lyrics: lyrics(["old one", "old two"], source: "old")
            )
            let replacement = try store.prepare(
                for: track,
                lyrics: lyrics(["new one", "new two"], source: "new")
            )

            XCTAssertNil(
                store.project(
                    for: track,
                    lyricsFingerprint: oldProject.baseLyricsFingerprint
                )
            )
            XCTAssertEqual(store.latest(for: track), replacement)
        }
    }

    func testSamePersistentIDRemainsSeparateAcrossPlayerSources() throws {
        try withStore { _, _, store in
            let unnamespaced = makeTrack(id: "shared", source: nil)
            var spotify = try store.prepare(
                for: unnamespaced,
                source: .spotify,
                lyrics: lyrics("spotify one", "spotify two")
            )
            try spotify.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 5)
            store.set(spotify)

            var music = try store.prepare(
                for: unnamespaced,
                source: .appleMusic,
                lyrics: lyrics("music one", "music two")
            )
            try music.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 9)
            store.set(music)

            XCTAssertEqual(
                store.latest(for: unnamespaced, source: .spotify)?.anchors.first?.playbackTime,
                5
            )
            XCTAssertEqual(
                store.latest(for: unnamespaced, source: .appleMusic)?.anchors.first?.playbackTime,
                9
            )
        }
    }

    func testLegacyTrackKeyMigratesOnRead() throws {
        try withStore { defaults, key, store in
            let track = makeTrack(id: "legacy", source: .spotify)
            let project = try TapSyncProject(track: track, lyrics: lyrics("one", "two"))
            let legacyKey = TrackIdentity.legacyStorageKey(for: track)
            defaults.set(
                try JSONEncoder().encode([legacyKey: project]),
                forKey: key
            )

            XCTAssertEqual(store.latest(for: track), project)

            store.flush()
            XCTAssertNil(defaults.data(forKey: key))
            let reopened = TapSyncProjectStore(defaults: defaults, key: key)
            XCTAssertNil(reopened.latest(forTrackKey: legacyKey))
            XCTAssertEqual(reopened.latest(for: track), project)
            XCTAssertNil(reopened.latest(for: makeTrack(id: "legacy", source: .appleMusic)))
        }
    }

    func testHotReadAndEditDoNotLoadOrRewriteUnrelatedProjects() throws {
        let suite = "lyrinotch.tap-sync.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(RecordingDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "projects"
        let first = makeTrack(id: "first")
        let other = makeTrack(id: "other")
        var project = try TapSyncProject(track: first, lyrics: lyrics("a", "b"))
        let unrelated = try TapSyncProject(track: other, lyrics: lyrics("c", "d"))
        defaults.set(try JSONEncoder().encode([project.trackKey: project, unrelated.trackKey: unrelated]), forKey: key)

        let store = TapSyncProjectStore(defaults: defaults, key: key)
        XCTAssertEqual(store.latest(for: first), project)
        defaults.resetLog()
        for _ in 0..<30 { XCTAssertEqual(store.latest(for: first), project) }
        try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 4)
        store.set(project)
        store.flush()

        XCTAssertTrue(defaults.reads.isEmpty)
        XCTAssertEqual(Set(defaults.writes), ["\(key).v2.project.\(project.trackKey)", "\(key).v2.index"])
        let reopened = TapSyncProjectStore(defaults: defaults, key: key)
        XCTAssertEqual(reopened.latest(for: first), project)
        XCTAssertEqual(reopened.latest(for: other), unrelated)
    }

    func testRapidEditsAndUndoAreVisibleAcrossAlreadyOpenInstances() throws {
        let suite = "lyrinotch.tap-sync.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let writer = TapSyncProjectStore(defaults: defaults)
        let reader = TapSyncProjectStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer { writer.flush() }
        let track = makeTrack(id: "rapid")
        var project = try writer.prepare(for: track, lyrics: lyrics("a", "b"))
        XCTAssertEqual(reader.latest(for: track), project)
        for n in 1...100 {
            try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: Double(n))
            writer.set(project)
            XCTAssertEqual(writer.latest(for: track), project)
        }
        var loaded = try XCTUnwrap(reader.latest(for: track))
        XCTAssertEqual(loaded, project)
        XCTAssertTrue(loaded.undoLastEdit())
        XCTAssertEqual(loaded.anchors.first?.playbackTime, 99)
        reader.set(loaded)
        XCTAssertEqual(writer.latest(for: track), loaded)
        reader.flush()
        let reopened = TapSyncProjectStore(defaults: defaults)
        XCTAssertEqual(reopened.latest(for: track), loaded)
    }

    func testRemovalAndClearWinOverPendingWritesAndInvalidateOtherReaders() throws {
        try withStore { defaults, key, store in
            let other = TapSyncProjectStore(defaults: defaults, key: key)
            let track = makeTrack(id: "pending")
            var project = try store.prepare(for: track, lyrics: lyrics("original"))
            XCTAssertEqual(other.latest(for: track), project)
            for time in 1...20 {
                try project.recordOrReplaceAnchor(lineIndex: 0, playbackTime: Double(time))
                store.set(project)
            }
            store.remove(for: track)
            XCTAssertNil(other.latest(for: track))
            store.set(project)
            XCTAssertEqual(other.latest(for: track), project)
            try store.prepare(for: makeTrack(id: "second"), lyrics: lyrics("second"))
            store.set(project)
            defaults.set("untouched", forKey: "another-setting")
            other.clearAll()
            store.flush()
            XCTAssertNil(store.latest(for: track))
            XCTAssertNil(TapSyncProjectStore(defaults: defaults, key: key).latest(for: track))
            XCTAssertEqual(defaults.string(forKey: "another-setting"), "untouched")
            XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(key) })
        }
    }

    func testDamagedIndexDoesNotLoseOtherProjects() throws {
        try withStore { defaults, key, store in
            let track = makeTrack(id: "survivor")
            let project = try store.prepare(for: track, lyrics: lyrics("first"))
            store.flush()
            defaults.set(Data([0xff]), forKey: "\(key).v2.index")
            let reopened = TapSyncProjectStore(defaults: defaults, key: key)
            XCTAssertEqual(reopened.latest(for: track), project)
            try reopened.prepare(for: makeTrack(id: "another"), lyrics: lyrics("second"))
            reopened.flush()
            XCTAssertEqual(TapSyncProjectStore(defaults: defaults, key: key).latest(for: track), project)
            defaults.removeObject(forKey: "\(key).v2.index")
            XCTAssertEqual(TapSyncProjectStore(defaults: defaults, key: key).latest(for: track), project)
        }
    }

    func testRestoredProjectSurvivesEvictionAndCanUndo() throws {
        try withStore(maximumEntries: 1) { defaults, key, store in
            let track = makeTrack(id: "restored")
            var draft = try TapSyncProject(track: track, lyrics: lyrics("first", "second"))
            try draft.recordOrReplaceAnchor(lineIndex: 0, playbackTime: 5, updatedAt: Date(timeIntervalSince1970: 1))
            try store.prepare(for: makeTrack(id: "recent"), lyrics: lyrics("other"), updatedAt: Date(timeIntervalSince1970: 2))
            store.set(draft.restored(at: Date(timeIntervalSince1970: 3)))
            let reopened = TapSyncProjectStore(defaults: defaults, key: key)
            var restored = try XCTUnwrap(reopened.latest(for: track))
            XCTAssertEqual(restored.anchors, draft.anchors)
            XCTAssertTrue(restored.undoLastEdit())
            XCTAssertTrue(restored.anchors.isEmpty)
        }
    }

    func testUnencodableMetadataCannotEvictAnExistingDraft() throws {
        try withStore(maximumEntries: 1) { defaults, key, store in
            let track = makeTrack(id: "keep")
            let project = try store.prepare(for: track, lyrics: lyrics("saved draft"))
            let badTrack = makeTrack(id: "bad-duration")
            var invalid = lyrics("invalid metadata")
            invalid.matchedTrack = LyricsMatchMetadata(title: "bad", artist: "artist", duration: .nan)
            store.set(try TapSyncProject(track: badTrack, lyrics: invalid))

            XCTAssertNil(store.latest(for: badTrack))
            store.flush()
            XCTAssertEqual(TapSyncProjectStore(defaults: defaults, key: key).latest(for: track), project)
        }
    }

    func testMaximumEntryBoundEvictsOldestProject() throws {
        try withStore(maximumEntries: 2) { defaults, key, store in
            let first = makeTrack(id: "first")
            let second = makeTrack(id: "second")
            let third = makeTrack(id: "third")
            try store.prepare(
                for: first,
                lyrics: lyrics("one"),
                updatedAt: Date(timeIntervalSince1970: 1)
            )
            try store.prepare(
                for: second,
                lyrics: lyrics("two"),
                updatedAt: Date(timeIntervalSince1970: 2)
            )
            try store.prepare(
                for: third,
                lyrics: lyrics("three"),
                updatedAt: Date(timeIntervalSince1970: 3)
            )

            XCTAssertNil(store.latest(for: first))
            XCTAssertNotNil(store.latest(for: second))
            XCTAssertNotNil(store.latest(for: third))
            store.flush()
            let reopened = TapSyncProjectStore(defaults: defaults, key: key)
            XCTAssertNil(reopened.latest(for: first))
            XCTAssertEqual(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("\(key).v2.project.") }.count, 2)
        }
    }

    func testRemoveAndClearAll() throws {
        try withStore { _, _, store in
            let first = makeTrack(id: "first")
            let second = makeTrack(id: "second")
            try store.prepare(for: first, lyrics: lyrics("one"))
            try store.prepare(for: second, lyrics: lyrics("two"))

            store.remove(for: first)
            XCTAssertNil(store.latest(for: first))
            XCTAssertNotNil(store.latest(for: second))

            store.clearAll()
            XCTAssertNil(store.latest(for: second))
        }
    }

    func testUnsupportedSchemaFailsClosedWithoutCrashing() throws {
        try withStore { defaults, key, store in
            let track = makeTrack(id: "corrupt")
            let project = try TapSyncProject(track: track, lyrics: lyrics("one"))
            let encoded = try JSONEncoder().encode([project.trackKey: project])
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: encoded) as? [String: [String: Any]]
            )
            var encodedProject = try XCTUnwrap(object[project.trackKey])
            encodedProject["schemaVersion"] = 999
            object[project.trackKey] = encodedProject
            defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: key)

            XCTAssertNil(store.latest(for: track))
        }
    }

    func testCorruptEntryDoesNotHideOrEraseOtherProjects() throws {
        try withStore { defaults, key, store in
            let validTrack = makeTrack(id: "valid")
            let corruptTrack = makeTrack(id: "corrupt")
            let valid = try TapSyncProject(track: validTrack, lyrics: lyrics("valid line"))
            let corrupt = try TapSyncProject(track: corruptTrack, lyrics: lyrics("bad line"))
            let encoded = try JSONEncoder().encode([
                valid.trackKey: valid,
                corrupt.trackKey: corrupt
            ])
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: encoded) as? [String: [String: Any]]
            )
            var corruptObject = try XCTUnwrap(object[corrupt.trackKey])
            corruptObject["schemaVersion"] = 999
            object[corrupt.trackKey] = corruptObject
            defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: key)

            XCTAssertEqual(store.latest(for: validTrack), valid)
            XCTAssertNil(store.latest(for: corruptTrack))

            let newTrack = makeTrack(id: "new")
            try store.prepare(for: newTrack, lyrics: lyrics("new line"))
            XCTAssertEqual(store.latest(for: validTrack), valid)
            XCTAssertNotNil(store.latest(for: newTrack))
        }
    }

    private func withStore(
        maximumEntries: Int = 100,
        _ body: (UserDefaults, String, TapSyncProjectStore) throws -> Void
    ) throws {
        let suite = "lyrinotch.tap-sync.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "tap-projects"
        let store = TapSyncProjectStore(
            defaults: defaults,
            key: key,
            maximumEntries: maximumEntries
        )
        defer { store.flush() }
        try body(defaults, key, store)
    }

    private func lyrics(_ lines: String...) -> LyricsSnapshot {
        lyrics(lines, source: "plain-provider")
    }

    private func lyrics(_ lines: [String], source: String) -> LyricsSnapshot {
        LyricsSnapshot(availability: .plain, plainLines: lines, source: source)
    }

    private func makeTrack(
        id: String,
        source: MusicPlayerSource? = .spotify
    ) -> Track {
        Track(
            id: id,
            name: "Song",
            artist: "Artist",
            album: "Album",
            duration: 120,
            position: 0,
            isPlaying: true,
            source: source
        )
    }
}

/// Count defaults accesses independently of timing or the size of the test machine.
private final class RecordingDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var readLog = [String]()
    private var writeLog = [String]()
    var reads: [String] { lock.withLock { readLog } }
    var writes: [String] { lock.withLock { writeLog } }

    func resetLog() {
        lock.withLock {
            readLog.removeAll()
            writeLog.removeAll()
        }
    }

    override func data(forKey defaultName: String) -> Data? {
        lock.withLock { readLog.append(defaultName) }
        return super.data(forKey: defaultName)
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { writeLog.append(defaultName) }
        super.set(value, forKey: defaultName)
    }
}
