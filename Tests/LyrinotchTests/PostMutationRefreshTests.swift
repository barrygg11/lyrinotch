import Observation
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class PostMutationRefreshTests: XCTestCase {
    @MainActor
    func testSameTrackPollOvertakingManualClearReloadsLyricsOnce() async {
        await assertSingleReload { $0.clearStoredManualLyrics() }
    }

    @MainActor
    func testSameTrackPollOvertakingFullClearReloadsLyricsOnce() async {
        await assertSingleReload { $0.clearStoredLyricsAndOffsets() }
    }

    @MainActor
    func testInvalidLRCInterruptingManualClearStillReloadsLyricsOnce() async {
        await assertSingleReload(interruptWithInvalidLRC: true) { $0.clearStoredManualLyrics() }
    }

    @MainActor
    func testInvalidLRCInterruptingFullClearStillReloadsLyricsOnce() async {
        await assertSingleReload(interruptWithInvalidLRC: true) { $0.clearStoredLyricsAndOffsets() }
    }

    @MainActor
    func testInvalidLRCBeforeQueuedRemovalFinishesRestoresAutomaticLyrics() async {
        let fixture = Fixture()
        let model = fixture.makeModel()
        defer { model.stop() }
        // The import begins in the same main-actor turn as the removal.
        XCTAssertTrue(model.useAutomaticLyrics())
        await importLRC(into: model)
        await fulfillment(of: [fixture.refreshStarted], timeout: 2)
        fixture.releaseRefresh()
        await model.waitForManualTimelinePersistence()
        await assertReloadedOnce(model, fixture: fixture)
    }

    @MainActor
    func testInvalidLRCWithoutPendingReloadKeepsTheExistingSelection() async {
        let fixture = Fixture()
        fixture.releaseRefresh()
        let model = fixture.makeModel()
        defer { model.stop() }
        await importLRC(into: model)
        await model.waitForManualTimelinePersistence()
        await model.tick()
        XCTAssertFalse(model.isFetchingLyrics)
        XCTAssertEqual(fixture.lookupCount, 0)
        XCTAssertEqual(model.lyrics.plainLines, ["Old selection"])
    }

    @MainActor
    private func assertSingleReload(
        interruptWithInvalidLRC: Bool = false, after clear: (AppModel) -> Void
    ) async {
        let fixture = Fixture()
        let model = fixture.makeModel()
        defer { model.stop() }
        clear(model)
        await fulfillment(of: [fixture.refreshStarted], timeout: 2)

        if interruptWithInvalidLRC {
            await importLRC(into: model)
            XCTAssertEqual(model.lyricsTimelineOperationStatusText, L10n.t("lrc_import.no_timed_lyrics"))
        }

        // Finish the regular poll first, making the clear's player sample stale.
        await model.tick()
        fixture.releaseRefresh()
        await model.waitForManualTimelinePersistence()
        await assertReloadedOnce(model, fixture: fixture)
    }

    @MainActor
    private func assertReloadedOnce(_ model: AppModel, fixture: Fixture) async {
        // tick() launches the lyrics lookup separately. Wait for publication
        // only if that lookup is still pending when the player query returns.
        if model.isFetchingLyrics {
            let loaded = expectation(description: "Automatic lyrics published")
            withObservationTracking {
                _ = model.isFetchingLyrics
            } onChange: {
                loaded.fulfill()
            }
            await fulfillment(of: [loaded], timeout: 2)
        }
        XCTAssertEqual(model.lyrics.plainLines, ["Automatic lyrics"])
        XCTAssertNil(fixture.pins.snapshot(for: fixture.track))

        for _ in 0..<2 {
            await model.tick()
            XCTAssertFalse(model.isFetchingLyrics)
        }
        XCTAssertEqual(fixture.lookupCount, 1)
    }

    @MainActor
    private func importLRC(into model: AppModel) async {
        let url = URL(fileURLWithPath: "/selection.lrc")
        XCTAssertTrue(model.importLocalLRC(from: url, for: model.localLRCSelection))
        let finished = expectation(description: "Import completed before the pending player lookup")
        withObservationTracking {
            _ = model.isImportingLocalLRC
        } onChange: {
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertFalse(model.isImportingLocalLRC)
    }

    @MainActor
    func testValidLRCReplacesPendingClearRefreshWithoutAutomaticLookup() async {
        let fixture = Fixture()
        let model = fixture.makeModel(lrcText: "[00:01]Imported lyrics")
        defer { model.stop() }
        model.clearStoredManualLyrics()
        await fulfillment(of: [fixture.refreshStarted], timeout: 2)

        await importLRC(into: model)
        fixture.releaseRefresh()
        await model.waitForManualTimelinePersistence()
        await model.tick()

        XCTAssertFalse(model.isFetchingLyrics)
        XCTAssertEqual(fixture.lookupCount, 0)
        XCTAssertEqual(model.lyrics.lines.first?.text, "Imported lyrics")
        XCTAssertEqual(fixture.pins.snapshot(for: fixture.track)?.lines.first?.text, "Imported lyrics")
    }

    @MainActor
    func testNewManualSelectionSupersedesPendingClearRefresh() async {
        let fixture = Fixture()
        let model = fixture.makeModel()
        defer { model.stop() }
        model.clearStoredManualLyrics()
        await fulfillment(of: [fixture.refreshStarted], timeout: 2)

        let hit = LyricsSearchHit(
            id: "replacement", trackName: fixture.track.name, artistName: fixture.track.artist,
            hasSynced: false, sourceLabel: "LRCLIB",
            snapshot: LyricsSnapshot(availability: .plain, plainLines: ["New selection"], source: "lrclib")
        )
        model.prepareLyricsSearch()
        model.lyricsSearch.hits = [hit]
        XCTAssertTrue(model.applyLyricsSearchHit(hit))
        fixture.releaseRefresh()
        await model.waitForManualTimelinePersistence()
        await model.tick()

        XCTAssertFalse(model.isFetchingLyrics)
        XCTAssertEqual(fixture.lookupCount, 0)
        XCTAssertEqual(model.lyrics.plainLines, ["New selection"])
        XCTAssertEqual(fixture.pins.snapshot(for: fixture.track)?.plainLines, ["New selection"])
    }
}

@MainActor
private final class Fixture {
    let track = Track(id: "refresh", name: "Song", artist: "Artist", album: nil,
                      duration: 180, position: 5, isPlaying: false, source: .spotify)
    let pins = PinnedLyricsStore.ephemeral()
    let refreshStarted = XCTestExpectation(description: "Player lookup after clear started")
    private let gate = AsyncStream<Void>.makeStream()
    private var delayFirstSample = true
    private(set) var lookupCount = 0

    func releaseRefresh() {
        gate.continuation.finish()
    }

    func makeModel(lrcText: String = "Lyrics without timestamps") -> AppModel {
        let player = NowPlayingSnapshot(availability: .ready, track: track)
        let original = LyricsSnapshot(availability: .plain, plainLines: ["Old selection"], source: "lrclib")
        pins.set(original, for: track)
        let service = LyricsService(fetcher: AutomaticLyrics(), pinnedLyricsStore: pins)
        let model = AppModel(
            store: .ephemeral(), lyricsService: service, trackOffsetStore: .ephemeral(),
            tapSyncStore: .ephemeral(),
            lyricsSnapshotOverride: { [weak self] track in
                self?.lookupCount += 1
                return await service.snapshot(for: track)
            },
            nowPlayingSnapshotOverride: { [weak self] in
                if let self, self.delayFirstSample {
                    self.delayFirstSample = false
                    self.refreshStarted.fulfill()
                    for await _ in self.gate.stream {}
                }
                return player
            },
            artworkImageOverride: { _, _ in nil },
            translate: { _, _ in nil },
            localLRCImportOverride: { url in
                try LocalLRCImporter().load(data: Data(lrcText.utf8), fileName: url.lastPathComponent)
            },
            micCalibrationLikelyUsefulOverride: { false },
            rendersOverlay: false
        )
        model.nowPlaying = player
        model.lastTrackKey = "ready|" + TrackIdentity(track: track).storageKey
        model.lyrics = original
        return model
    }
}

private struct AutomaticLyrics: LyricsFetching {
    func fetch(for track: Track) async throws -> LyricsSnapshot {
        LyricsSnapshot(availability: .plain, plainLines: ["Automatic lyrics"], source: "lrclib")
    }
}
