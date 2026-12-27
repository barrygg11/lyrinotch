import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class SettingsDataTests: XCTestCase {
    @MainActor
    func testLegacyHTTPCacheRespectsClearScope() async throws {
        let fixture = await Fixture()
        let url = try XCTUnwrap(URL(string: "https://lyrics.invalid/example"))
        let request = URLRequest(url: url)
        let response = URLResponse(url: url, mimeType: "text/plain", expectedContentLength: 1, textEncodingName: nil)
        let entry = CachedURLResponse(response: response, data: Data([42]), storagePolicy: .allowedInMemoryOnly)
        fixture.legacyCache.storeCachedResponse(entry, for: request)
        fixture.model.clearStoredManualLyrics()
        await fixture.model.waitForManualTimelinePersistence()
        XCTAssertNotNil(fixture.legacyCache.cachedResponse(for: request))
        fixture.model.clearLyricsCaches()
        await fixture.model.waitForManualTimelinePersistence()
        XCTAssertNil(fixture.legacyCache.cachedResponse(for: request))
        fixture.legacyCache.storeCachedResponse(entry, for: request)
        fixture.model.clearStoredLyricsAndOffsets()
        await fixture.model.waitForManualTimelinePersistence()
        XCTAssertNil(fixture.legacyCache.cachedResponse(for: request))
    }

    @MainActor
    func testClearingCachesRefetchesUnpinnedLyricsAndKeepsEdits() async {
        let fixture = await Fixture()
        var unpinned = fixture.track
        unpinned.id = "cached-only"
        let first = await fixture.service.snapshot(for: unpinned)
        let cached = await fixture.service.snapshot(for: unpinned)
        XCTAssertEqual(first.plainLines, ["lookup 1"])
        XCTAssertEqual(cached, first)

        fixture.model.clearLyricsCaches()
        await fixture.model.waitForManualTimelinePersistence()

        let reloaded = await fixture.service.snapshot(for: unpinned)
        XCTAssertEqual(reloaded.plainLines, ["lookup 2"])
        fixture.assertManualLyricsIntact()
        XCTAssertEqual(fixture.offsets.offset(for: fixture.track)?.offsetSeconds, 0.5)
        XCTAssertEqual(fixture.model.currentTrackAutoOffsetSeconds, 0.5)
    }

    @MainActor
    func testClearingTrackOffsetsPreservesPinnedLyricsProjectsAndGlobalTiming() async {
        let fixture = await Fixture()

        fixture.model.clearStoredTrackOffsets()
        await fixture.model.waitForManualTimelinePersistence()

        XCTAssertNil(fixture.offsets.offset(for: fixture.track))
        XCTAssertNil(fixture.model.currentTrackAutoOffsetSeconds)
        XCTAssertNil(fixture.model.offsetCalibrationStatusText)
        XCTAssertEqual(fixture.model.globalLyricOffsetSeconds, -1)
        fixture.assertManualLyricsIntact()
    }

    @MainActor
    func testClearingManualLyricsRemovesPinsAndDraftsButKeepsStoredOffsets() async {
        let fixture = await Fixture()
        let savedOffset = fixture.offsets.offset(for: fixture.track)

        fixture.model.clearStoredManualLyrics()
        await fixture.model.waitForManualTimelinePersistence()

        XCTAssertNil(fixture.pins.snapshot(for: fixture.track))
        XCTAssertNil(fixture.pins.snapshot(for: fixture.otherTrack))
        XCTAssertNil(fixture.projects.latest(for: fixture.track))
        XCTAssertNil(fixture.model.tapSyncProject)
        XCTAssertNil(fixture.model.lyricsTimelineOperationStatusText)
        XCTAssertEqual(fixture.offsets.offset(for: fixture.track), savedOffset)
        // No replacement timeline is loaded, so the saved offset must not be applied.
        XCTAssertNil(fixture.model.currentTrackAutoOffsetSeconds)
        XCTAssertEqual(fixture.model.globalLyricOffsetSeconds, -1)
    }
}

@MainActor
private struct Fixture {
    let track = Track(
        id: "draft", name: "Draft", artist: "Artist", album: nil,
        duration: 180, position: 5, isPlaying: true, source: .spotify
    )
    let otherTrack = Track(
        id: "selection", name: "Selection", artist: "Artist", album: nil,
        duration: 120, position: 0, isPlaying: false, source: .appleMusic
    )
    let pins = PinnedLyricsStore.ephemeral()
    let offsets = TrackLyricOffsetStore.ephemeral()
    let projects = TapSyncProjectStore.ephemeral()
    let legacyCache = URLCache(memoryCapacity: 128_000, diskCapacity: 0)
    let service: LyricsService
    let model: AppModel

    init() async {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(preferredLanguage: L10n.current, lyricOffsetSeconds: -1))
        service = LyricsService(fetcher: CountingFetcher(), pinnedLyricsStore: pins)
        model = AppModel(
            store: store, lyricsService: service, trackOffsetStore: offsets, tapSyncStore: projects,
            legacyResponseCache: legacyCache,
            lyricsSnapshotOverride: { _ in .skipped },
            nowPlayingSnapshotOverride: { .noTrack },
            artworkImageOverride: { _, _ in nil },
            translate: { _, _ in nil },
            micCalibrationLikelyUsefulOverride: { false },
            rendersOverlay: false
        )
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track)
        model.lyrics = LyricsSnapshot(availability: .plain, plainLines: ["Verse", "Chorus"], source: "lrclib")
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        model.nudgeTrackAutoOffset(by: 0.5)
        await model.waitForManualTimelinePersistence()

        // Include a regular selection from another player as well as the Tap Sync output.
        await service.apply(manualSnapshot: LyricsSnapshot(availability: .plain, plainLines: ["Selected"]), to: otherTrack)
        assertManualLyricsIntact()
        XCTAssertEqual(offsets.offset(for: track)?.offsetSeconds, 0.5)
    }

    func assertManualLyricsIntact(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(pins.snapshot(for: otherTrack)?.plainLines, ["Selected"], file: file, line: line)
        XCTAssertEqual(pins.snapshot(for: track)?.source, TapSyncProject.outputSource, file: file, line: line)
        XCTAssertEqual(projects.latest(for: track)?.anchors.count, 1, file: file, line: line)
        XCTAssertEqual(model.tapSyncAnchorCount, 1, file: file, line: line)
        XCTAssertEqual(model.lyrics.source, TapSyncProject.outputSource, file: file, line: line)
    }
}

private actor CountingFetcher: LyricsFetching {
    private var calls = 0

    func fetch(for track: Track) async throws -> LyricsSnapshot {
        calls += 1
        return LyricsSnapshot(availability: .plain, plainLines: ["lookup \(calls)"])
    }
}
