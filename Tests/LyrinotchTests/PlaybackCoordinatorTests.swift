import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class PlaybackCoordinatorTests: XCTestCase {
    @MainActor
    func testMinuteBudgetCountsStartupAndAllWakesBeforeSixtySeconds() async {
        // Half-open interval [0, 60), no AppleScript latency. An absent
        // player costs a local process check, never a player lookup.
        let cases: [(NowPlayingSnapshot, Int, Int)] = [
            (sample(playing: true), 75, 75),
            (sample(playing: false), 12, 12),
            (.noTrack, 8, 8),
            (.init(availability: .error), 8, 8),
            (.playerNotRunning, 5, 0)
        ]
        for (snapshot, wakes, lookups) in cases {
            let clock = PlaybackFixture()
            clock.running = snapshot.availability != .playerNotRunning
            let coordinator = PlaybackCoordinator(environment: clock.environment)
            defer { coordinator.stop() }
            let end = clock.now + .seconds(60)
            var ticks = 0
            var reads = 0
            coordinator.start {
                ticks += 1
                guard !coordinator.runningPlayers.isEmpty else { return .playerNotRunning }
                reads += 1
                // Mirror the model's defer, including during automatic ticks.
                coordinator.didRefresh(snapshot)
                return snapshot
            }
            while let next = clock.deadline, next < end, clock.firings < 100 {
                await clock.fire()
            }
            XCTAssertEqual(clock.firings, wakes, snapshot.availability.rawValue)
            XCTAssertEqual(clock.processChecks, wakes)
            XCTAssertEqual(ticks, clock.running ? wakes : 1)
            XCTAssertEqual(reads, lookups)
            XCTAssertNotNil(clock.deadline)
        }
    }

    @MainActor
    func testMissedLaunchNotificationRecoversAndExitClearsOnce() async {
        let clock = PlaybackFixture()
        clock.running = false
        let coordinator = PlaybackCoordinator(environment: clock.environment)
        defer { coordinator.stop() }
        let playing = sample(playing: true)
        var snapshots: [NowPlayingSnapshot] = []
        coordinator.start {
            let snapshot: NowPlayingSnapshot = !coordinator.runningPlayers.isEmpty ? playing : .playerNotRunning
            snapshots.append(snapshot)
            return snapshot
        }
        for _ in 0..<5 { await clock.fire() }
        XCTAssertEqual(clock.delay, .seconds(30))
        XCTAssertEqual(snapshots, [.playerNotRunning])

        clock.running = true
        await clock.fire()
        XCTAssertEqual(snapshots.last, playing)
        XCTAssertEqual(clock.delay, .milliseconds(800))

        clock.running = false
        clock.notify()
        XCTAssertEqual(clock.delay, .milliseconds(500))
        await clock.fire()
        await clock.fire()
        XCTAssertEqual(snapshots, [.playerNotRunning, playing, .playerNotRunning])
        XCTAssertEqual(clock.delay, .seconds(5))

        clock.now += .seconds(1)
        clock.running = true
        clock.notify()
        XCTAssertEqual(clock.delay, .milliseconds(100))
        await clock.fire()
        XCTAssertEqual(snapshots.last, playing)
    }

    @MainActor
    func testBurstWhilePausedAndDuringReadProducesOneTrailingRead() async {
        let clock = PlaybackFixture()
        let coordinator = PlaybackCoordinator(environment: clock.environment)
        defer { coordinator.stop() }
        let paused = sample(playing: false)
        let playing = sample(playing: true)
        var reads = 0
        coordinator.start {
            reads += 1
            if reads == 2 {
                for _ in 0..<100 { clock.notify() }
                XCTAssertNil(clock.deadline)
                return paused
            }
            return reads == 1 ? paused : playing
        }
        await clock.fire()
        let replaced = clock.pending
        for _ in 0..<100 { clock.notify() }
        XCTAssertEqual(clock.schedules, 3)
        XCTAssertEqual(clock.delay, .milliseconds(500))
        clock.now += .milliseconds(450)
        clock.notify()
        XCTAssertEqual(clock.delay, .milliseconds(50))
        await replaced?()
        XCTAssertEqual(reads, 1)
        await clock.fire()
        XCTAssertEqual(clock.delay, .milliseconds(500))
        await clock.fire()
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(clock.delay, .milliseconds(800))
        XCTAssertEqual(clock.schedules, 5)
    }

    @MainActor
    func testManualRefreshKeepsBackoffAndResumesWithoutWaitingForIdleFallback() async {
        let clock = PlaybackFixture()
        let coordinator = PlaybackCoordinator(environment: clock.environment)
        defer { coordinator.stop() }
        let paused = sample(playing: false)
        coordinator.start { paused }
        await clock.fire()
        XCTAssertEqual(clock.delay, .milliseconds(1_500))
        coordinator.didRefresh(paused)
        XCTAssertEqual(clock.delay, .seconds(3))
        await clock.fire()
        XCTAssertEqual(clock.delay, .seconds(6))
        coordinator.didRefresh(sample(playing: false, source: .appleMusic))
        XCTAssertEqual(clock.delay, .milliseconds(1_500))
        coordinator.didRefresh(sample(playing: true))
        XCTAssertEqual(clock.delay, .milliseconds(800))
        coordinator.didRefresh(.noTrack)
        coordinator.didRefresh(.noTrack)
        XCTAssertEqual(clock.delay, .seconds(5))
        coordinator.didRefresh(.init(availability: .error))
        XCTAssertEqual(clock.delay, .milliseconds(2_500))
    }

    @MainActor
    func testStopAndRestartRejectOldObserverAndInFlightCompletion() async {
        let clock = PlaybackFixture()
        let coordinator = PlaybackCoordinator(pollIntervalMs: 1, environment: clock.environment)
        let playing = sample(playing: true)
        var reads = 0
        coordinator.start {
            coordinator.stop()
            XCTAssertNil(clock.subscription)
            coordinator.start {
                reads += 1
                return playing
            }
            return .playerNotRunning
        }
        coordinator.start {
            XCTFail("Duplicate start replaced the reader")
            return .noTrack
        }
        let staleNotification = clock.observer
        let staleTimer = clock.pending
        await clock.fire()
        XCTAssertEqual(clock.schedules, 2)
        XCTAssertTrue(coordinator.isRunning)
        XCTAssertNotNil(clock.subscription)
        await staleTimer?()
        await clock.fire()
        XCTAssertEqual(clock.delay, .milliseconds(200))
        coordinator.didRefresh(.noTrack)
        staleNotification?()
        XCTAssertEqual(clock.delay, .milliseconds(2_500))
        XCTAssertEqual(clock.schedules, 4)
        coordinator.stop()
        XCTAssertNil(clock.subscription)
        XCTAssertFalse(coordinator.isRunning)
        clock.notify()
        coordinator.didRefresh(.noTrack)
        await clock.fire()
        XCTAssertEqual(clock.schedules, 4)
        XCTAssertEqual(reads, 1)
    }

    @MainActor
    func testSuppliedPlayerCanResumeAfterAbsenceWithoutLocalProcesses() async {
        let clock = PlaybackFixture()
        clock.running = false
        var reads = 0
        let playing = sample(playing: true)
        let coordinator = PlaybackCoordinator(environment: clock.environment, snapshotOverride: {
            reads += 1
            return reads == 1 ? .playerNotRunning : playing
        })
        defer { coordinator.stop() }
        coordinator.start { await coordinator.snapshot(preferredSource: nil) }
        await clock.fire()
        await clock.fire()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(clock.processChecks, 0)
        XCTAssertEqual(clock.delay, .milliseconds(800))
    }

    @MainActor
    func testModelManualTickUsesOverrideWithoutPlayerOrSubscription() async {
        let clock = PlaybackFixture()
        clock.running = false
        let model = AppModel(
            playbackEnvironment: clock.environment,
            store: .ephemeral(),
            trackOffsetStore: .ephemeral(),
            tapSyncStore: .ephemeral(),
            nowPlayingSnapshotOverride: { .noTrack },
            rendersOverlay: false
        )
        await model.tick()
        XCTAssertEqual(model.nowPlaying, .noTrack)
        XCTAssertEqual(clock.processChecks, 0)
        XCTAssertNil(clock.observer)
        XCTAssertNil(clock.deadline)
    }

    private func sample(playing: Bool, source: MusicPlayerSource = .spotify) -> NowPlayingSnapshot {
        .init(
            availability: .ready,
            track: Track(id: "fixture", name: "Test", artist: "Artist", album: nil,
                         duration: 120, position: 3, isPlaying: playing, source: source)
        )
    }
}

/// Only explicit fire() calls advance this clock. Keep obsolete callbacks
/// callable so the tests can exercise deliveries racing cancellation.
@MainActor
private final class PlaybackFixture {
    var now = ContinuousClock.Instant.now
    var running = true
    var processChecks = 0
    var schedules = 0
    var firings = 0
    weak var subscription: AnyObject?
    var observer: PlaybackCoordinator.Wake?
    var deadline: ContinuousClock.Instant?
    var pending: (@MainActor @Sendable () async -> Void)?
    var delay: Duration? { deadline.map { now.duration(to: $0) } }

    var environment: PlaybackCoordinator.Environment {
        .init(
            runningPlayers: {
                self.processChecks += 1
                return self.running ? [.spotify] : []
            },
            observe: { handler in
                let token = NSObject()
                self.subscription = token
                self.observer = handler
                return token
            },
            now: { self.now },
            schedule: { deadline, action in
                self.schedules += 1
                self.deadline = deadline
                self.pending = action
                return {}
            }
        )
    }

    func notify() { observer?() }

    func fire() async {
        guard let deadline, let pending else { return XCTFail("Missing scheduled wakeup") }
        now = deadline
        self.deadline = nil
        self.pending = nil
        firings += 1
        await pending()
    }
}
