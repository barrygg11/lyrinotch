import AppKit
import LyrinotchCore

/// One pending wakeup or one in-flight read. The model owns snapshot validation
/// and applies the result before returning the state that should set the cadence.
@MainActor
final class PlaybackCoordinator {
    typealias Instant = ContinuousClock.Instant
    typealias Tick = @MainActor () async -> NowPlayingSnapshot
    typealias Wake = @MainActor @Sendable () -> Void
    typealias Cancel = @Sendable () -> Void

    @MainActor
    struct Environment {
        var runningPlayers: @MainActor () -> Set<MusicPlayerSource>
        /// Retain the subscription only for the lifetime of a running session.
        var observe: @MainActor (@escaping Wake) -> AnyObject? = { _ in nil }
        var now: @MainActor () -> Instant = { .now }
        var schedule: @MainActor (Instant, @escaping @MainActor @Sendable () async -> Void) -> Cancel = { deadline, fire in
            let task = Task { @MainActor in
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                guard !Task.isCancelled else { return }
                await fire()
            }
            return { task.cancel() }
        }

        static var live: Self {
            Self(
                runningPlayers: {
                    Set(MusicPlayerSource.allCases.filter { source in
                        let app: TargetPlayerApp = source == .spotify ? .spotify : .appleMusic
                        return NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue)
                            .contains { !$0.isTerminated }
                    })
                },
                observe: { PlaybackNotifications(wake: $0) }
            )
        }

        /// Overrides have no dependency on apps or notifications on this Mac.
        static var simulated: Self { Self(runningPlayers: { Set(MusicPlayerSource.allCases) }) }
    }

    let transport: PlaybackService
    private let nowPlayingService = NowPlayingService()
    private let snapshotOverride: (() async -> NowPlayingSnapshot)?
    private let environment: Environment
    private var cadence: PlaybackPollCadence
    private var tick: Tick?
    private var subscription: AnyObject?
    private var cancel: Cancel?
    private var session = 0
    private var deadline: Instant?
    private var lastRead: Instant?
    private var wakePending = false

    var isRunning: Bool { tick != nil }
    var runningPlayers: Set<MusicPlayerSource> { environment.runningPlayers() }

    init(
        pollIntervalMs: Int = 800,
        environment: Environment? = nil,
        transport: PlaybackService = PlaybackService(),
        snapshotOverride: (() async -> NowPlayingSnapshot)? = nil
    ) {
        self.environment = environment ?? (snapshotOverride == nil ? .live : .simulated)
        self.transport = transport
        self.snapshotOverride = snapshotOverride
        self.cadence = PlaybackPollCadence(pollIntervalMs: pollIntervalMs)
    }

    func snapshot(preferredSource: MusicPlayerSource?) async -> NowPlayingSnapshot {
        let startedAt = Date()
        let snapshot: NowPlayingSnapshot
        if let snapshotOverride {
            snapshot = await snapshotOverride()
        } else {
            snapshot = await nowPlayingService.snapshot(
                preferredSource: preferredSource,
                runningSources: runningPlayers
            )
        }
        AppDiagnostics.shared.recordPlayback(
            availability: snapshot.availability,
            source: snapshot.source,
            latencyMilliseconds: Int(Date().timeIntervalSince(startedAt) * 1_000)
        )
        return snapshot
    }

    func start(_ tick: @escaping Tick) {
        guard !isRunning else { return }
        self.tick = tick
        subscription = environment.observe { [weak self, session] in
            guard let self, self.session == session else { return }
            self.requestWake()
        }
        schedule(at: environment.now())
    }

    func stop() {
        session &+= 1
        tick = nil
        subscription = nil
        cancel?()
        cancel = nil
        deadline = nil
        lastRead = nil
        wakePending = false
        cadence.reset()
    }

    deinit { cancel?() }

    /// A manual tick can resume playback while a long fallback is pending.
    /// During a scheduled tick its return value accounts for this sample once.
    func didRefresh(_ snapshot: NowPlayingSnapshot) {
        guard let deadline else { return }
        let now = environment.now()
        lastRead = now
        let next = now + cadence.nextDelay(after: snapshot)
        schedule(at: wakePending ? min(deadline, next) : next)
    }

    private func requestWake() {
        guard isRunning, !wakePending else { return }
        wakePending = true
        // While reading, keep one trailing request so a track change racing
        // an AppleScript response is not lost. A burst never postpones a read.
        guard let deadline else { return }
        let earlier = wakeDeadline(at: environment.now())
        if earlier < deadline { schedule(at: earlier) }
    }

    private func wakeDeadline(at now: Instant) -> Instant {
        let settled = now + .milliseconds(100)
        guard let lastRead else { return settled }
        return max(settled, lastRead + .milliseconds(500))
    }

    private func schedule(at deadline: Instant) {
        guard self.deadline != deadline else { return }
        cancel?()
        self.deadline = deadline
        cancel = environment.schedule(deadline) { [weak self, session] in
            guard let self, self.session == session, self.deadline == deadline,
                  let tick = self.tick else { return }
            self.deadline = nil
            self.lastRead = self.environment.now()
            let signalled = self.wakePending
            self.wakePending = false

            // After the first confirmed absence, only check the local process
            // list. The first read after quitting still clears the model/UI.
            let snapshot: NowPlayingSnapshot
            if self.snapshotOverride == nil, self.cadence.playerWasAbsent, self.runningPlayers.isEmpty {
                snapshot = .playerNotRunning
            } else {
                snapshot = await tick()
            }
            guard self.session == session, !Task.isCancelled else { return }
            self.cancel = nil
            // A launch hint can arrive before the player finishes starting.
            // Give it a short fallback even if this read still reports idle.
            if signalled { self.cadence.reset() }
            let now = self.environment.now()
            let next = now + self.cadence.nextDelay(after: snapshot)
            self.schedule(at: self.wakePending ? min(next, self.wakeDeadline(at: now)) : next)
        }
    }
}

/// Interpolate position between active reads. Back off only while the same
/// idle state persists, including the same loaded track when paused.
private struct PlaybackPollCadence {
    private let interval: Duration
    private var previous: NowPlayingAvailability?
    private var pausedTrack: TrackIdentity?
    private var delay: Duration = .zero

    var playerWasAbsent: Bool { previous == .playerNotRunning }

    init(pollIntervalMs: Int) {
        interval = .milliseconds(max(200, pollIntervalMs))
    }

    mutating func reset() {
        previous = nil
        pausedTrack = nil
        delay = .zero
    }

    mutating func nextDelay(after snapshot: NowPlayingSnapshot) -> Duration {
        let paused = snapshot.availability == .ready && !snapshot.track.isPlaying
        let identity = paused ? snapshot.trackIdentity : nil
        if previous != snapshot.availability || identity != pausedTrack { delay = .zero }
        previous = snapshot.availability
        pausedTrack = identity
        switch snapshot.availability {
        case .ready where !paused:
            delay = .zero
        case .ready:
            delay = min(.seconds(6), max(.milliseconds(1_500), delay * 2))
        case .noTrack, .error:
            delay = min(.seconds(10), max(.milliseconds(2_500), delay * 2))
        case .playerNotRunning:
            delay = min(.seconds(30), max(.milliseconds(2_500), delay * 2))
        }
        return max(interval, delay)
    }
}

/// Distributed messages are untrusted hints. Never read a track, position or
/// player state from their payload. Fallback reads also cover dropped hints.
@MainActor
private final class PlaybackNotifications: NSObject {
    private let workspace = NSWorkspace.shared.notificationCenter
    private let distributed = DistributedNotificationCenter.default()
    private let wake: PlaybackCoordinator.Wake

    init(wake: @escaping PlaybackCoordinator.Wake) {
        self.wake = wake
        super.init()
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.addObserver(self, selector: #selector(workspaceChanged), name: name, object: nil)
        }
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            // AppKit suspends ordinary distributed delivery while inactive.
            distributed.addObserver(
                self, selector: #selector(playerChanged), name: Notification.Name(name),
                object: nil, suspensionBehavior: .deliverImmediately
            )
        }
    }

    @objc nonisolated private func workspaceChanged(_ notification: Notification) {
        if notification.name != NSWorkspace.didWakeNotification {
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let identifier = app.bundleIdentifier, TargetPlayerApp(rawValue: identifier) != nil
            else { return }
        }
        Task { @MainActor [weak self] in self?.wake() }
    }

    // DistributedNotificationCenter delivers on the main thread.
    @objc private func playerChanged(_ notification: Notification) { wake() }

    deinit {
        workspace.removeObserver(self)
        distributed.removeObserver(self)
    }
}
