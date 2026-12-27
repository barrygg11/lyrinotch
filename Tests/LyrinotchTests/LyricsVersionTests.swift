import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class LyricsVersionTests: XCTestCase {
    @MainActor
    func testPickerRejectsAnotherTrackAnotherPlayerAndInterveningEdits() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        let selected = try XCTUnwrap(model.localLRCSelection)
        let url = URL(fileURLWithPath: "/unused.lrc")
        var other = fixture.track
        other.id = "another"
        model.nowPlaying = .init(availability: .ready, track: other)
        let draft = try fixture.projects.prepare(for: other, lyrics: fixture.original)
        XCTAssertFalse(model.importLocalLRC(from: url, for: selected))
        XCTAssertEqual(fixture.projects.latest(for: other), draft)
        model.nowPlaying = .init(availability: .ready, track: fixture.track, source: .appleMusic)
        XCTAssertFalse(model.importLocalLRC(from: url, for: selected))
        model.nowPlaying = .init(availability: .ready, track: fixture.track)
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        XCTAssertFalse(model.importLocalLRC(from: url, for: selected))
        XCTAssertFalse(model.isImportingLocalLRC)
        XCTAssertEqual(model.tapSyncAnchorCount, 1)
        await model.waitForManualTimelinePersistence()
        XCTAssertNil(fixture.pins.snapshot(for: other))
    }

    @MainActor
    func testReimportingScaledLyricsKeepsPreviousTapProjectAfterRelaunch() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        let old = try XCTUnwrap(model.tapSyncProject)
        XCTAssertTrue(old.canUndo)
        for _ in 0..<2 {
            let target = try XCTUnwrap(model.localLRCSelection)
            model.nowPlaying.track.position = 7
            XCTAssertTrue(model.importLocalLRC(from: URL(fileURLWithPath: "/test.lrc"), for: target))
            for _ in 0..<250 where model.isImportingLocalLRC {
                try await Task.sleep(for: .milliseconds(4))
            }
            XCTAssertFalse(model.isImportingLocalLRC)
            XCTAssertEqual(model.lyrics.lines.last?.time ?? 0, 172.8, accuracy: 0.001)
        }
        await model.waitForManualTimelinePersistence()
        XCTAssertNil(fixture.projects.latest(for: fixture.track))
        let reopened = fixture.model()
        reopened.lyrics = try XCTUnwrap(fixture.pins.snapshot(for: fixture.track))
        reopened.prepareLyricsSearch()
        XCTAssertEqual(reopened.lyricsSearch.previousVersion?.project, old)
        XCTAssertTrue(reopened.restorePreviousLyrics())
        await reopened.waitForManualTimelinePersistence()
        XCTAssertEqual(fixture.pins.snapshot(for: fixture.track)?.source, TapSyncProject.outputSource)
        XCTAssertTrue(reopened.canStartTapSync)
        reopened.prepareTapSync()
        XCTAssertEqual(reopened.tapSyncProject?.anchors, old.anchors)
        XCTAssertEqual(reopened.tapSyncProject?.canUndo, true)
        reopened.undoTapSyncAnchor()
        XCTAssertEqual(reopened.tapSyncAnchorCount, 0)
        await reopened.waitForManualTimelinePersistence()
    }

    @MainActor
    func testRapidRepeatedSearchSelectionKeepsEditableBackup() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        let original = try XCTUnwrap(model.tapSyncProject)
        model.prepareLyricsSearch()
        model.lyricsSearch.hits = [fixture.hit]
        XCTAssertTrue(model.applyLyricsSearchHit(fixture.hit))
        XCTAssertTrue(model.applyLyricsSearchHit(fixture.hit))
        await model.waitForManualTimelinePersistence()
        XCTAssertTrue(model.restorePreviousLyrics())
        await model.waitForManualTimelinePersistence()
        let restored = try XCTUnwrap(fixture.projects.latest(for: fixture.track))
        XCTAssertEqual(restored.anchors, original.anchors)
        XCTAssertTrue(restored.canUndo)
    }

    @MainActor
    func testSearchRestoreSwapsVersionsAndDoesNotCrossPlayers() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        model.prepareLyricsSearch()
        model.lyricsSearch.hits = [fixture.hit]
        XCTAssertTrue(model.applyLyricsSearchHit(fixture.hit))
        await model.waitForManualTimelinePersistence()
        XCTAssertTrue(fixture.hit.isCurrentVersion(of: model.lyrics))
        model.nowPlaying = .init(availability: .ready, track: fixture.track, source: .appleMusic)
        XCTAssertFalse(model.restorePreviousLyrics())
        model.prepareLyricsSearch()
        XCTAssertNil(model.lyricsSearch.previousVersion)
        model.nowPlaying = .init(availability: .ready, track: fixture.track)
        model.prepareLyricsSearch()
        XCTAssertTrue(model.restorePreviousLyrics())
        XCTAssertTrue(model.canStartTapSync)
        XCTAssertTrue(model.restorePreviousLyrics())
        await model.waitForManualTimelinePersistence()
        XCTAssertTrue(fixture.hit.isCurrentVersion(of: model.lyrics))
        XCTAssertEqual(fixture.pins.snapshot(for: fixture.track), model.lyrics)
        XCTAssertNil(fixture.projects.latest(for: fixture.track))
        XCTAssertEqual(model.lyricsSearch.previousVersion?.project?.anchors.count, 1)
    }

    @MainActor
    func testAutomaticSelectionKeepsDraftAndClearDoesNotStrandOpenSearch() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        model.prepareLyricsSearch()
        XCTAssertTrue(model.useAutomaticLyrics())
        await model.waitForManualTimelinePersistence()
        for _ in 0..<250 where model.isFetchingLyrics { try await Task.sleep(for: .milliseconds(4)) }
        XCTAssertNil(fixture.pins.snapshot(for: fixture.track))
        XCTAssertEqual(model.lyrics, fixture.original)
        XCTAssertEqual(model.lyricsSearch.previousVersion?.project?.anchors.count, 1)
        XCTAssertTrue(model.restorePreviousLyrics())
        model.lyricsSearch.hits = [fixture.hit]
        model.clearStoredManualLyrics()
        await model.waitForManualTimelinePersistence()
        XCTAssertTrue(model.lyricsSearch.isActive)
        XCTAssertNotNil(model.lyricsSearch.targetTrackKey)
        XCTAssertTrue(model.lyricsSearch.hits.isEmpty)
        XCTAssertNil(model.lyricsSearch.previousVersion)
        XCTAssertNil(fixture.store.lyricsHistory.previous(for: TrackIdentity(track: fixture.track)))
        XCTAssertFalse(model.restorePreviousLyrics())
    }

    @MainActor
    func testRecommendationsUseVisibleStrongMatchesAndDistinctRows() async throws {
        let fixture = Fixture()
        let model = fixture.model()
        model.prepareLyricsSearch()
        var distant = fixture.hit
        distant.duration = 195
        var wrong = fixture.hit
        wrong.artistName = "Unrelated"
        var other = fixture.hit
        other.duration = 184
        other.sourceLabel = "Alternate"
        let rows = [distant, wrong, other, fixture.hit]
        model.lyricsSearch.run(search: { _ in rows })
        for _ in 0..<250 where model.lyricsSearch.isSearching { try await Task.sleep(for: .milliseconds(4)) }
        let search = model.lyricsSearch
        XCTAssertEqual(Set(search.hits.map(\.id)).count, 4)
        let best = try XCTUnwrap(search.hits.last)
        XCTAssertEqual(search.recommendationID, best.id)
        search.selectedHitID = best.id
        XCTAssertEqual(search.selectedHit, best)
        search.sourceFilter = "Alternate"
        XCTAssertNil(search.selectedHitID)
        XCTAssertEqual(search.recommendationID, search.visibleHits.first?.id)
        search.hits = [distant, wrong]
        search.clearFilters()
        XCTAssertNil(search.recommendationID)
        XCTAssertEqual(model.lyrics, fixture.original)
    }

    @MainActor
    func testHistoryEvictionAndClearIncludeUnindexedData() throws {
        let name = "lyrinotch.test.history." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let history = LyricsHistoryStore(defaults: defaults, key: "history", limit: 1)
        let fixture = Fixture()
        let first = TrackIdentity(track: fixture.track)
        var second = fixture.track
        second.id = "new"
        let version = LyricsHistoryStore.Version(snapshot: fixture.original, project: nil)
        XCTAssertTrue(history.save(version, for: first))
        XCTAssertTrue(history.save(version, for: TrackIdentity(track: second)))
        XCTAssertNil(history.previous(for: first))
        defaults.removeObject(forKey: "history")
        history.clearAll()
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("history.") })
    }
}

@MainActor
private struct Fixture {
    let store = PreferencesStore.ephemeral()
    let pins = PinnedLyricsStore.ephemeral()
    let projects = TapSyncProjectStore.ephemeral()
    let track = Track(id: "version", name: "Song", artist: "Performer", album: nil,
                      duration: 180, position: 3, isPlaying: false, source: .spotify)
    let original = LyricsSnapshot(availability: .plain, plainLines: ["One", "Two", "Three"], source: "lrclib")

    var hit: LyricsSearchHit {
        LyricsSearchHit(id: "lrclib-test", trackName: track.name, artistName: track.artist, duration: 180,
                        hasSynced: true, sourceLabel: "LRCLIB", snapshot: LyricsSnapshot(
                            availability: .synced,
                            lines: [.init(time: 1, text: "New"), .init(time: 10, text: "Version")],
                            source: "lrclib"
                        ))
    }

    func model() -> AppModel {
        let snapshot = NowPlayingSnapshot(availability: .ready, track: track)
        store.save(AppPreferences(preferredLanguage: L10n.current))
        let model = AppModel(
            store: store, lyricsService: LyricsService(pinnedLyricsStore: pins), trackOffsetStore: .ephemeral(),
            tapSyncStore: projects, lyricsSnapshotOverride: { _ in original },
            nowPlayingSnapshotOverride: { snapshot }, artworkImageOverride: { _, _ in nil },
            localLRCImportOverride: { _ in
                try LocalLRCImporter().load(data: Data("[00:01]A\n[00:05]B\n[03:30]C".utf8))
            }, micCalibrationLikelyUsefulOverride: { false }, rendersOverlay: false
        )
        model.nowPlaying = snapshot
        model.lastTrackKey = "ready|" + TrackIdentity(track: track).storageKey
        model.lyrics = original
        return model
    }
}
