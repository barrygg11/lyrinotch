import Observation
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class PlaybackCacheTests: XCTestCase {
    @MainActor
    func testNextPreviousReuseCachedResultsAndRefreshEvictsOnlyCurrentSong() async {
        let player = TestPlayer()
        let provider = CountingProvider()
        let model = AppModel(
            playbackService: PlaybackService(executor: player),
            store: .ephemeral(), lyricsService: LyricsService(fetcher: provider, pinnedLyricsStore: .ephemeral()),
            trackOffsetStore: .ephemeral(), tapSyncStore: .ephemeral(),
            nowPlayingSnapshotOverride: { await player.snapshot() },
            artworkImageOverride: { _, _ in nil }, rendersOverlay: false
        )
        defer { model.stop() }
        await model.tick()
        await assertLyrics(model, "A")
        await model.runPlayback(.next)
        await assertLyrics(model, "B")
        await model.runPlayback(.previous)
        await assertLyrics(model, "A")
        let visited = await provider.requests
        XCTAssertEqual(visited, ["A", "B"])

        await model.tick(forceLyrics: true)
        await assertLyrics(model, "A")
        await model.runPlayback(.next)
        await assertLyrics(model, "B")
        let refreshed = await provider.requests
        XCTAssertEqual(refreshed, ["A", "B", "A"])
    }

    @MainActor
    func testStoppingAnUnfinishedLoadAllowsTheSameSongToResume() async {
        let player = TestPlayer()
        let started = expectation(description: "Original lookup suspended")
        var pending: CheckedContinuation<LyricsSnapshot, Never>?
        var requests = 0
        let model = AppModel(
            store: .ephemeral(), lyricsService: LyricsService(pinnedLyricsStore: .ephemeral()),
            trackOffsetStore: .ephemeral(), tapSyncStore: .ephemeral(),
            lyricsSnapshotOverride: { track in
                requests += 1
                if requests == 1 {
                    return await withCheckedContinuation { continuation in
                        pending = continuation
                        started.fulfill()
                    }
                }
                return LyricsSnapshot(availability: .plain, plainLines: [track.name])
            },
            nowPlayingSnapshotOverride: { await player.snapshot() },
            artworkImageOverride: { _, _ in nil }, rendersOverlay: false
        )
        defer { model.stop() }
        await model.tick()
        await fulfillment(of: [started], timeout: 2)
        model.stop()
        XCTAssertFalse(model.isFetchingLyrics)
        await model.tick()
        await assertLyrics(model, "A")
        pending?.resume(returning: LyricsSnapshot(availability: .plain, plainLines: ["stale"]))
        await model.tick()
        XCTAssertEqual(model.lyrics.plainLines, ["A"])
        XCTAssertEqual(requests, 2)
    }

    @MainActor
    private func assertLyrics(_ model: AppModel, _ name: String) async {
        if model.isFetchingLyrics {
            let loaded = expectation(description: "Published lyrics for " + name)
            withObservationTracking {
                _ = model.isFetchingLyrics
            } onChange: {
                loaded.fulfill()
            }
            await fulfillment(of: [loaded], timeout: 2)
        }
        XCTAssertNil(model.lastError)
        XCTAssertEqual(model.lyrics.plainLines, [name])
    }
}

private actor TestPlayer: AppleScriptExecuting {
    var title = "A"

    func run(script: String) async throws -> String {
        title = title == "A" ? "B" : "A"
        return "OK"
    }

    func snapshot() -> NowPlayingSnapshot {
        let track = Track(id: title, name: title, artist: "Artist", album: nil,
                          duration: 200, position: 5, isPlaying: false, source: .spotify)
        return NowPlayingSnapshot(availability: .ready, track: track)
    }
}

private actor CountingProvider: LyricsFetching {
    private(set) var requests: [String] = []

    func fetch(for track: Track) async throws -> LyricsSnapshot {
        requests.append(track.name)
        return LyricsSnapshot(availability: .plain, plainLines: [track.name])
    }
}
