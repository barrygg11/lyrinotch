import AppKit
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class AppTerminationTests: XCTestCase {
    @MainActor
    func testIdleQueueTerminatesImmediatelyWithoutReply() async {
        let queue = ManualTimelineMutationQueue()
        await queue.enqueue {}.value
        let termination = AppTermination()
        XCTAssertFalse(termination.hasStarted)
        let result = termination.request(prepare: queue.beginTermination) {
            XCTFail("Immediate termination must not send a deferred reply")
        }
        XCTAssertEqual(result, .terminateNow)
        XCTAssertTrue(termination.hasStarted)
        XCTAssertTrue(queue.isTerminating)
    }

    @MainActor
    func testRepeatedQuitDrainsAcceptedWritesAndRepliesOnceAfterClear() async {
        let queue = ManualTimelineMutationQueue()
        let termination = AppTermination()
        let writing = expectation(description: "First write suspended")
        let finished = expectation(description: "Acknowledged after clear")
        let release = AsyncStream<Void>.makeStream()
        let log = MutationLog()
        queue.enqueue {
            writing.fulfill()
            for await _ in release.stream {}
            log.actions.append("write")
        }
        queue.enqueue { log.actions.append("clear") }

        let result = termination.request(prepare: queue.beginTermination) {
            XCTAssertEqual(log.actions, ["write", "clear"])
            log.actions.append("reply")
            // AppKit may check again during reply handling.
            XCTAssertEqual(Self.repeatQuit(termination), .terminateNow)
            finished.fulfill()
        }
        XCTAssertEqual(result, .terminateLater)
        await fulfillment(of: [writing], timeout: 2)
        XCTAssertEqual(Self.repeatQuit(termination), .terminateLater)
        let late = queue.enqueue { XCTFail("A late write must not recreate cleared data") }
        XCTAssertTrue(log.actions.isEmpty)
        release.continuation.finish()
        await late.value
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(log.actions, ["write", "clear", "reply"])
        XCTAssertNil(queue.beginTermination())
    }

    @MainActor
    func testImmediateQuitAfterTapKeepsProjectAndLatestPinnedTimeline() async {
        let pins = PinnedLyricsStore.ephemeral()
        let projects = TapSyncProjectStore.ephemeral()
        let model = makeModel(pins: pins, projects: projects) { .noTrack }
        let track = Track(id: "save", name: "Song", artist: "Artist", album: nil,
                          duration: 120, position: 3, isPlaying: false, source: .spotify)
        model.nowPlaying = .init(availability: .ready, track: track)
        model.lyrics = LyricsSnapshot(availability: .plain, plainLines: ["first", "second"])
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        let expected = model.lyrics
        XCTAssertEqual(expected.source, TapSyncProject.outputSource)

        let finished = expectation(description: "Saved the last tap before quitting")
        let result = AppTermination().request(prepare: model.prepareForTermination) {
            XCTAssertEqual(pins.snapshot(for: track), expected)
            XCTAssertEqual(projects.latest(for: track)?.anchors.count, 1)
            finished.fulfill()
        }
        XCTAssertEqual(result, .terminateLater)
        await fulfillment(of: [finished], timeout: 2)
    }

    @MainActor
    func testImmediateQuitAfterClearRemovesPinsWithoutStartingRefresh() async {
        let pins = PinnedLyricsStore.ephemeral()
        let projects = TapSyncProjectStore.ephemeral()
        let model = makeModel(pins: pins, projects: projects) {
            XCTFail("Quitting must not start another player lookup")
            return .noTrack
        }
        let track = Track(id: "quit", name: "Song", artist: "Artist", album: nil,
                          duration: 120, position: 3, isPlaying: false, source: .spotify)
        model.nowPlaying = .init(availability: .ready, track: track)
        model.lyrics = LyricsSnapshot(availability: .plain, plainLines: ["first", "second"])
        pins.set(model.lyrics, for: track)
        model.prepareTapSync()
        model.recordTapSyncAnchorNow()
        XCTAssertNotNil(projects.latest(for: track))
        model.clearStoredManualLyrics()

        let finished = expectation(description: "Cleared local data before quitting")
        let result = AppTermination().request(prepare: model.prepareForTermination) {
            XCTAssertNil(pins.snapshot(for: track))
            XCTAssertNil(projects.latest(for: track))
            finished.fulfill()
        }
        XCTAssertEqual(result, .terminateLater)
        await fulfillment(of: [finished], timeout: 2)
    }

    @MainActor
    func testAlreadyRunningRefreshDoesNotDelayExit() async {
        let started = expectation(description: "Refresh suspended after local clear")
        let gate = RefreshGate()
        let model = makeModel(pins: .ephemeral(), projects: .ephemeral()) {
            await withCheckedContinuation { continuation in
                gate.continuation = continuation
                started.fulfill()
            }
        }
        model.clearStoredManualLyrics()
        await fulfillment(of: [started], timeout: 2)
        defer { gate.continuation?.resume(returning: .noTrack) }

        // Do not release the lookup until shutdown has completed. A cancelled
        // lookup may still be waiting for a player or network response.
        if let pending = model.prepareForTermination() {
            let finished = expectation(description: "Shutdown did not wait for refresh")
            Task {
                await pending.value
                finished.fulfill()
            }
            await fulfillment(of: [finished], timeout: 2)
        }
    }

    @MainActor
    private static func repeatQuit(_ termination: AppTermination) -> NSApplication.TerminateReply {
        termination.request(prepare: {
            XCTFail("Repeated requests must reuse the first shutdown")
            return nil
        }, reply: {
            XCTFail("Repeated requests must not reply twice")
        })
    }

    @MainActor
    private func makeModel(
        pins: PinnedLyricsStore,
        projects: TapSyncProjectStore,
        nowPlaying: @escaping () async -> NowPlayingSnapshot
    ) -> AppModel {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(preferredLanguage: L10n.current))
        return AppModel(
            store: store,
            lyricsService: LyricsService(pinnedLyricsStore: pins),
            trackOffsetStore: .ephemeral(),
            tapSyncStore: projects,
            lyricsSnapshotOverride: { _ in .skipped },
            nowPlayingSnapshotOverride: nowPlaying,
            artworkImageOverride: { _, _ in nil },
            translate: { _, _ in nil },
            micCalibrationLikelyUsefulOverride: { false },
            rendersOverlay: false
        )
    }
}

@MainActor
private final class MutationLog {
    var actions: [String] = []
}

@MainActor
private final class RefreshGate {
    var continuation: CheckedContinuation<NowPlayingSnapshot, Never>?
}
