import Observation
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

@MainActor
private final class CalibrationProbe: LyricOffsetCalibrating {
    var state: LyricOffsetCalibrator.State = .idle
    var onStateChange: ((LyricOffsetCalibrator.State) -> Void)?
    var starts = 0
    var microphoneAccessDenied = false

    func start(
        lyricTimes: [TimeInterval], position: @escaping () -> TimeInterval,
        isPlaying: @escaping () -> Bool, isRouteCurrent: @escaping () -> Bool,
        duration: TimeInterval, currentTotalOffset: TimeInterval
    ) {
        starts += 1
        send(.listening(progress: 0))
    }

    func stop() { send(.idle) }
    func send(_ newState: LyricOffsetCalibrator.State) {
        state = newState
        onStateChange?(newState)
    }
}

@MainActor
private final class CalibrationFixture {
    let probe = CalibrationProbe()
    let offsets = TrackLyricOffsetStore.ephemeral()
    var track = Track(id: "consent", name: "Track", artist: "Artist", album: nil,
                      duration: 180, position: 0, isPlaying: true, source: .spotify)
    let lyrics = LyricsSnapshot(availability: .synced, lines: [
        .init(time: 1, text: "One"), .init(time: 5, text: "Two"), .init(time: 9, text: "Three")
    ], source: "lrclib")
    var snapshotReads = 0
    var isPlaying = true
    var route: AudioOutputProbe.Route = .speakers
    var input: String? = "first-mic"
    var routeChecks = 0
    var retryDelay: @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    func coordinator(automatic: Bool) -> CalibrationCoordinator {
        let coordinator = CalibrationCoordinator(
            calibrator: probe, store: offsets, micLikelyUseful: nil,
            environment: {
                self.routeChecks += 1
                return (self.route, self.input)
            },
            waitForRetry: retryDelay
        )
        coordinator.playback = {
            .init(track: self.track, lyrics: self.lyrics, clock: PlaybackClock(isPlaying: self.isPlaying),
                  automatic: automatic, globalOffset: 0)
        }
        return coordinator
    }

    func model(automatic: Bool = false) -> AppModel {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(autoCalibrateLyricOffset: automatic))
        let playing = NowPlayingSnapshot(availability: .ready, track: track)
        let model = AppModel(
            store: store, lyricsService: LyricsService(pinnedLyricsStore: .ephemeral()),
            trackOffsetStore: offsets, tapSyncStore: .ephemeral(),
            lyricsSnapshotOverride: { _ in self.lyrics },
            nowPlayingSnapshotOverride: {
                self.snapshotReads += 1
                var snapshot = NowPlayingSnapshot(availability: .ready, track: self.track)
                snapshot.track.isPlaying = self.isPlaying
                return snapshot
            },
            artworkImageOverride: { _, _ in nil },
            offsetCalibrator: probe, micCalibrationLikelyUsefulOverride: { true },
            calibrationEnvironment: {
                let input = AudioOutputProbe.inputIdentity(deviceUID: self.input)
                return (self.route, AudioOutputProbe.microphoneIdentity(
                    outputIdentity: self.route.rawValue, inputIdentity: input
                ))
            },
            waitForCalibrationRetry: retryDelay, rendersOverlay: false
        )
        model.lastTrackKey = "ready|" + TrackIdentity(track: track).storageKey
        model.nowPlaying = playing
        model.lyrics = lyrics
        return model
    }
}

final class CalibrationCoordinatorTests: XCTestCase {
    @MainActor
    func testPauseClearsEvidenceWithoutResettingTheAutomaticAttemptLimit() {
        let fixture = CalibrationFixture()
        let coordinator = fixture.coordinator(automatic: true)
        defer { coordinator.stop() }
        for attempt in 1...LyricCalibrationPolicy.maxAutomaticAttempts {
            coordinator.startIfEnabled()
            XCTAssertEqual(fixture.probe.starts, attempt)
            fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
            coordinator.playbackPaused()
            XCTAssertNil(coordinator.currentOffset)
        }
        coordinator.startIfEnabled()
        XCTAssertEqual(fixture.probe.starts, LyricCalibrationPolicy.maxAutomaticAttempts)
        XCTAssertEqual(coordinator.statusText, L10n.t("offset_cal.use_manual"))
        XCTAssertNil(fixture.offsets.offset(for: fixture.track))
    }

    @MainActor
    func testRouteChangesIgnoreManualTimingAndRetireAutomaticTiming() {
        let fixture = CalibrationFixture()
        let coordinator = fixture.coordinator(automatic: false)
        defer { coordinator.stop() }
        coordinator.nudgeOffset(by: 0.25)
        coordinator.checkAudioRoute(for: fixture.track)
        XCTAssertEqual(fixture.routeChecks, 0)
        XCTAssertEqual(coordinator.currentOffset?.source, "manual")

        coordinator.recalibrate(trackKey: "ready") { _ in XCTFail("Lyrics are already synced") }
        fixture.probe.send(.succeeded(offset: 0.5, confidence: 0.95))
        XCTAssertEqual(coordinator.currentOffset?.source, "auto")
        fixture.input = "second-mic"
        coordinator.checkAudioRoute(for: fixture.track)
        XCTAssertNil(coordinator.currentOffset)
        XCTAssertNil(fixture.offsets.offset(for: fixture.track))
    }
}

final class CalibrationPrivacyTests: XCTestCase {
    @MainActor
    func testSimultaneousRouteAndTrackChangePreservesIncomingManualOffset() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        fixture.probe.send(.succeeded(offset: 0.5, confidence: 0.95))
        XCTAssertEqual(model.currentTrackAutoOffsetSeconds, 0.5)

        fixture.track.id = "next-track"
        fixture.input = "replacement-mic"
        fixture.offsets.set(
            TrackLyricOffsetEntry(
                offsetSeconds: -0.25, confidence: 1, source: "manual",
                lyricsFingerprint: fixture.lyrics.timelineFingerprint(duration: fixture.track.duration)
            ),
            for: fixture.track
        )
        await model.tick()
        if model.isFetchingLyrics {
            let loaded = expectation(description: "Incoming song has a validated timeline")
            withObservationTracking {
                _ = model.isFetchingLyrics
            } onChange: {
                loaded.fulfill()
            }
            await fulfillment(of: [loaded], timeout: 1)
        }
        XCTAssertEqual(fixture.offsets.offset(for: fixture.track)?.offsetSeconds, -0.25)
        XCTAssertEqual(model.currentTrackAutoOffsetSeconds, -0.25)
        XCTAssertEqual(fixture.probe.starts, 1)
    }

    @MainActor
    func testModelObservesCalibrationStatusAndConfirmedOffset() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.setLyricOffsetSeconds(0.5)
        model.recalibrateCurrentTrackOffset()

        let status = expectation(description: "Listening progress reaches Settings")
        withObservationTracking {
            _ = model.offsetCalibrationStatusText
        } onChange: {
            status.fulfill()
        }
        fixture.probe.send(.listening(progress: 0.25))
        XCTAssertEqual(model.offsetCalibrationStatusText, L10n.t("offset_cal.listening", 25))

        let offset = expectation(description: "Confirmed correction reaches the playhead")
        withObservationTracking {
            _ = model.effectiveLyricOffsetSeconds
        } onChange: {
            offset.fulfill()
        }
        fixture.probe.send(.succeeded(offset: 1.25, confidence: 0.95))
        await fulfillment(of: [status, offset], timeout: 1)
        XCTAssertEqual(model.currentTrackAutoOffsetSeconds, 0.75)
        XCTAssertEqual(model.effectiveLyricOffsetSeconds, 1.25)
        XCTAssertEqual(model.islandSyncSummaryText, L10n.t("island.sync_confidence", 95))
    }

    @MainActor
    func testRetiredCaptureCannotReplaceManualCorrectionOrStatus() {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        model.nudgeTrackAutoOffset(by: 0.25)
        let status = model.offsetCalibrationStatusText
        fixture.probe.send(.succeeded(offset: 1.25, confidence: 0.95))
        fixture.probe.send(.failed("Stale failure"))
        XCTAssertEqual(model.offsetCalibrationStatusText, status)
        XCTAssertEqual(model.currentTrackAutoOffsetSeconds, 0.25)
        XCTAssertEqual(fixture.offsets.offset(for: fixture.track)?.source, "manual")
    }

    @MainActor
    func testGlobalOffsetChangeEndsCalibrationAndKeepsSavedTrackOffset() async {
        for state in [LyricOffsetCalibrator.State.requestingPermission, .waitingForLyrics, .listening(progress: 0.47)] {
            let fixture = CalibrationFixture()
            let model = fixture.model()
            defer { model.stop() }
            model.nudgeTrackAutoOffset(by: 0.5)
            model.recalibrateCurrentTrackOffset()
            fixture.probe.send(state)
            XCTAssertNotNil(model.offsetCalibrationStatusText)

            model.nudgeLyricOffset(by: 0.5)
            XCTAssertEqual(fixture.probe.state, .idle)
            XCTAssertNil(model.offsetCalibrationStatusText)
            XCTAssertEqual(model.islandSyncSummaryText, L10n.t("island.sync_manual"))
            XCTAssertEqual(model.effectiveLyricOffsetSeconds, 1)
            let key = TrackLyricOffsetStore.trackKey(for: fixture.track)
            XCTAssertEqual(fixture.offsets.offset(forTrackKey: key)?.offsetSeconds, 0.5)
            await model.tick()
            XCTAssertNil(model.offsetCalibrationStatusText)
            XCTAssertEqual(fixture.probe.starts, 1)
        }
    }

    @MainActor
    func testGlobalOffsetChangeCancelsAutomaticConfirmation() async throws {
        let fixture = CalibrationFixture()
        let scheduled = expectation(description: "Confirmation scheduled")
        let finished = expectation(description: "Cancelled confirmation returned")
        var release: CheckedContinuation<Void, Never>?
        fixture.retryDelay = { _ in
            await withCheckedContinuation { continuation in
                release = continuation
                scheduled.fulfill()
            }
            XCTAssertTrue(Task.isCancelled)
            finished.fulfill()
        }
        let model = fixture.model()
        defer { model.stop() }
        model.setAutoCalibrateLyricOffset(true)
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        await fulfillment(of: [scheduled], timeout: 1)
        model.setLyricOffsetSeconds(-0.5)
        try XCTUnwrap(release).resume()
        await fulfillment(of: [finished], timeout: 1)
        XCTAssertNil(model.offsetCalibrationStatusText)
        XCTAssertNil(model.islandSyncSummaryText)
        XCTAssertEqual(fixture.probe.starts, 1)
        XCTAssertTrue(model.preferences.autoCalibrateLyricOffset)
    }

    @MainActor
    func testGlobalOffsetChangeRevokesManualStartWhileLyricsAreLoading() async throws {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.lyrics = .skipped
        model.recalibrateCurrentTrackOffset()
        XCTAssertTrue(model.isFetchingLyrics)
        model.setLyricOffsetSeconds(0.5)
        XCTAssertNil(model.offsetCalibrationStatusText)
        for _ in 0..<250 where fixture.snapshotReads == 0 {
            try await Task.sleep(for: .milliseconds(4))
        }
        XCTAssertEqual(fixture.snapshotReads, 1)
        XCTAssertEqual(model.lyrics, fixture.lyrics)
        XCTAssertEqual(fixture.probe.starts, 0)
        XCTAssertNil(model.islandSyncSummaryText)
    }

    @MainActor
    func testMissingInputRejectsOldAutomaticCorrectionButKeepsManualTiming() throws {
        for source in ["auto", "manual"] {
            let fixture = CalibrationFixture()
            fixture.input = nil
            let fingerprint = try XCTUnwrap(fixture.lyrics.timelineFingerprint(duration: fixture.track.duration))
            let oldIdentity = AudioOutputProbe.calibrationEnvironmentIdentity(
                outputIdentity: "speakers", inputIdentity: "unknown-input"
            )
            fixture.offsets.set(
                TrackLyricOffsetEntry(offsetSeconds: 0.3, confidence: 0.96, source: source,
                                      lyricsFingerprint: fingerprint, audioRoute: oldIdentity),
                forTrackKey: TrackLyricOffsetStore.trackKey(for: fixture.track)
            )
            let model = fixture.model()
            defer { model.stop() }
            model.setAutoCalibrateLyricOffset(true)
            XCTAssertEqual(model.currentTrackAutoOffsetSeconds, source == "manual" ? 0.3 : nil)
            XCTAssertEqual(fixture.probe.starts, 0)
        }
    }

    @MainActor
    func testUnknownMicrophoneBlocksCaptureUntilAnInputIsIdentified() {
        for input in [nil, "", " \n "] as [String?] {
            let fixture = CalibrationFixture()
            fixture.input = input
            let model = fixture.model()
            defer { model.stop() }
            model.setAutoCalibrateLyricOffset(true)
            XCTAssertEqual(fixture.probe.starts, 0)
            model.recalibrateCurrentTrackOffset()
            XCTAssertEqual(fixture.probe.starts, 0)
            XCTAssertEqual(model.offsetCalibrationStatusText, L10n.t("offset_cal.unknown_microphone"))
            fixture.input = "known-microphone"
            model.recalibrateCurrentTrackOffset()
            XCTAssertEqual(fixture.probe.starts, 1)
        }
    }

    @MainActor
    func testPauseEndsManualPassIncludingPendingPermissionAndLyricWait() async {
        for state in [LyricOffsetCalibrator.State.requestingPermission, .waitingForLyrics, .listening(progress: 0.2)] {
            let fixture = CalibrationFixture()
            let model = fixture.model()
            defer { model.stop() }
            model.recalibrateCurrentTrackOffset()
            fixture.probe.send(state)
            fixture.isPlaying = false
            await model.tick()
            XCTAssertEqual(fixture.probe.state, .idle)
            XCTAssertEqual(model.offsetCalibrationStatusText, L10n.t("offset_cal.skip_paused"))
            fixture.isPlaying = true
            await model.tick()
            XCTAssertEqual(fixture.probe.starts, 1)
            model.recalibrateCurrentTrackOffset()
            XCTAssertEqual(fixture.probe.starts, 2)
        }
    }

    @MainActor
    func testPauseCancelsPendingManualConfirmationBeforeResume() async throws {
        let fixture = CalibrationFixture()
        let waiting = expectation(description: "Manual retry scheduled")
        let finished = expectation(description: "Old retry released after resume")
        var release: CheckedContinuation<Void, Never>?
        fixture.retryDelay = { _ in
            await withCheckedContinuation { continuation in
                release = continuation
                waiting.fulfill()
            }
            XCTAssertTrue(Task.isCancelled)
            finished.fulfill()
        }
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        await fulfillment(of: [waiting], timeout: 1)
        fixture.isPlaying = false
        await model.tick()
        fixture.isPlaying = true
        await model.tick()
        try XCTUnwrap(release).resume()
        await fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(fixture.probe.starts, 1)
        XCTAssertNil(model.currentTrackAutoOffsetSeconds)
    }

    @MainActor
    func testAutomaticResumeCannotConfirmASampleFromBeforePause() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.setAutoCalibrateLyricOffset(true)
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        XCTAssertNil(model.currentTrackAutoOffsetSeconds)

        fixture.isPlaying = false
        await model.tick()
        fixture.isPlaying = true
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 2)
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        XCTAssertNil(model.currentTrackAutoOffsetSeconds)
    }

    @MainActor
    func testConfirmationCannotSwitchMicrophonesBeforeNextPlayerPoll() async {
        let fixture = CalibrationFixture()
        let retry = expectation(description: "Confirmation timer fired")
        fixture.retryDelay = { _ in retry.fulfill() }
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        fixture.input = "replacement-mic"
        await fulfillment(of: [retry], timeout: 1)
        XCTAssertEqual(fixture.probe.starts, 1)
        XCTAssertEqual(model.offsetCalibrationStatusText, L10n.t("offset_cal.route_changed"))
    }

    @MainActor
    func testUnrecognizedOutputCannotStartAutomaticCapture() {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        fixture.route = .unknown
        model.setAutoCalibrateLyricOffset(true)
        XCTAssertEqual(fixture.probe.starts, 0)
    }

    @MainActor
    func testRouteChangeStopsFirstCaptureWithoutSavedOffsetOrManualRetry() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        XCTAssertEqual(fixture.probe.starts, 1)
        fixture.route = .headphones
        await model.tick()
        XCTAssertEqual(fixture.probe.state, .idle)
        fixture.route = .speakers
        model.nowPlaying.track.isPlaying = false
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 1)
    }

    @MainActor
    func testDeniedPermissionEndsManualConsentEvenOnResume() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        fixture.probe.send(.permissionDenied)
        model.nowPlaying.track.isPlaying = false
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 1)
        XCTAssertEqual(model.offsetCalibrationStatusText, L10n.t("offset_cal.mic_denied"))
    }

    @MainActor
    func testAutomaticCalibrationWaitsForPermissionToBeRestored() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.setAutoCalibrateLyricOffset(true)
        fixture.probe.microphoneAccessDenied = true
        fixture.probe.send(.permissionDenied)
        model.nowPlaying.track.isPlaying = false
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 1)

        fixture.probe.microphoneAccessDenied = false
        model.nowPlaying.track.isPlaying = false
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 2)
    }

    @MainActor
    func testSuccessfulManualPassDoesNotRestartOnSameTrackResume() async {
        let fixture = CalibrationFixture()
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        XCTAssertEqual(fixture.probe.starts, 1)
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.95))
        XCTAssertEqual(model.currentTrackAutoOffsetSeconds, 0.4)
        model.nowPlaying.track.isPlaying = false
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 1)
        model.recalibrateCurrentTrackOffset()
        XCTAssertEqual(fixture.probe.starts, 2)
    }

    @MainActor
    func testContinuousPlaybackAllowsManualConfirmationButCompletionEndsConsent() async {
        let fixture = CalibrationFixture()
        let confirmation = expectation(description: "Second pass after an inconclusive measurement")
        fixture.retryDelay = { _ in confirmation.fulfill() }
        let model = fixture.model()
        defer { model.stop() }
        model.recalibrateCurrentTrackOffset()
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        XCTAssertNil(model.currentTrackAutoOffsetSeconds)
        await fulfillment(of: [confirmation], timeout: 1)
        XCTAssertEqual(fixture.probe.starts, 2)
        fixture.probe.send(.succeeded(offset: 0.4, confidence: 0.75))
        XCTAssertNotNil(model.currentTrackAutoOffsetSeconds)
        fixture.isPlaying = false
        await model.tick()
        fixture.isPlaying = true
        await model.tick()
        XCTAssertEqual(fixture.probe.starts, 2)
    }

    @MainActor
    func testDisablingWhileLyricsPendingRevokesForcedStart() async throws {
        let fixture = CalibrationFixture()
        let model = fixture.model(automatic: true)
        defer { model.stop() }
        model.lyrics = .skipped
        model.recalibrateCurrentTrackOffset()
        XCTAssertTrue(model.isFetchingLyrics)
        model.setAutoCalibrateLyricOffset(false)
        for _ in 0..<250 where fixture.snapshotReads == 0 {
            try await Task.sleep(for: .milliseconds(4))
        }
        XCTAssertEqual(fixture.snapshotReads, 1)
        XCTAssertEqual(model.lyrics, fixture.lyrics)
        XCTAssertEqual(fixture.probe.starts, 0)
    }
}
