import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

@MainActor
private final class TestAudioInput: CalibrationAudioInput {
    private(set) var isRunning = false
    private(set) var starts = 0
    var isPlaying = true

    func start(duration: TimeInterval, isRouteCurrent: () -> Bool) throws -> (AudioEnergyBuffer, TimeInterval) {
        starts += 1
        isRunning = true
        return (AudioEnergyBuffer(capacity: 10), 0.02)
    }

    func stop() { isRunning = false }
}

@MainActor
private final class TestRoute {
    var current = true
}

final class LyricOffsetCalibratorTests: XCTestCase {
    @MainActor
    func testCancelledLastWaitCannotEndReplacementCapture() async throws {
        let input = TestAudioInput()
        let lastWait = expectation(description: "Old pass is in its final wait")
        let newCapture = expectation(description: "Replacement pass started")
        let oldReturned = expectation(description: "Cancelled wait returned")
        var resume: CheckedContinuation<Void, Never>?
        var waits = 0
        let calibrator = LyricOffsetCalibrator(
            audioInput: input, authorizationStatus: { .authorized },
            waitForNextWindow: {
                waits += 1
                guard waits == LyricOffsetCalibrator.maximumWindowWaits else { return }
                await withCheckedContinuation { continuation in
                    resume = continuation
                    lastWait.fulfill()
                }
                oldReturned.fulfill()
            }
        )
        defer { calibrator.stop() }
        calibrator.onStateChange = { state in
            if state == .listening(progress: 0) { newCapture.fulfill() }
            if case .skipped = state { XCTFail("Cancelled pass reported a timeout") }
        }
        calibrator.start(lyricTimes: [110, 120, 130], position: { 0 }, isPlaying: { true },
                         isRouteCurrent: { true })
        await fulfillment(of: [lastWait], timeout: 2)
        let oldWait = try XCTUnwrap(resume)
        calibrator.start(lyricTimes: [1, 5, 9], position: { 0 }, isPlaying: { true },
                         isRouteCurrent: { true })
        await fulfillment(of: [newCapture], timeout: 2)
        oldWait.resume()
        await fulfillment(of: [oldReturned], timeout: 2)
        XCTAssertTrue(input.isRunning)
        XCTAssertEqual(input.starts, 1)
    }

    @MainActor
    func testChangingOutputWhileWaitingNeverOpensMicrophone() async {
        let input = TestAudioInput()
        let route = TestRoute()
        let calibrator = LyricOffsetCalibrator(audioInput: input, authorizationStatus: { .authorized })
        defer { calibrator.stop() }
        let resolved = expectation(description: "Wait ended")
        calibrator.onStateChange = { state in
            if state == .routeChanged || state == .listening(progress: 0) { resolved.fulfill() }
        }
        calibrator.start(lyricTimes: [1, 5, 9], position: { 0 }, isPlaying: { true },
                         isRouteCurrent: { route.current })
        XCTAssertEqual(calibrator.state, .waitingForLyrics)
        route.current = false
        await fulfillment(of: [resolved], timeout: 1)
        XCTAssertEqual(input.starts, 0)
        XCTAssertEqual(calibrator.state, .routeChanged)
    }

    @MainActor
    func testPauseStopsInputAndEndsThePassWithoutARetryableSkip() async {
        let input = TestAudioInput()
        let calibrator = LyricOffsetCalibrator(audioInput: input, authorizationStatus: { .authorized })
        defer { calibrator.stop() }
        let listening = expectation(description: "Capture started")
        let paused = expectation(description: "Pause ended capture")
        calibrator.onStateChange = { state in
            if state == .listening(progress: 0) { listening.fulfill() }
            if state == .paused { paused.fulfill() }
        }
        calibrator.start(lyricTimes: [1, 5, 9], position: { 0 }, isPlaying: { input.isPlaying },
                         isRouteCurrent: { true })
        await fulfillment(of: [listening], timeout: 1)
        XCTAssertTrue(input.isRunning)
        input.isPlaying = false
        await fulfillment(of: [paused], timeout: 1)
        XCTAssertFalse(input.isRunning)
        XCTAssertEqual(calibrator.state, .paused)
    }

    @MainActor
    func testDeviceChangeStopsInputEvenWhenEngineStillRuns() async {
        let input = TestAudioInput()
        let route = TestRoute()
        let calibrator = LyricOffsetCalibrator(audioInput: input, authorizationStatus: { .authorized })
        defer { calibrator.stop() }
        let listening = expectation(description: "Capture started")
        let stopped = expectation(description: "Device change discarded capture")
        calibrator.onStateChange = { state in
            if state == .listening(progress: 0) { listening.fulfill() }
            if state == .routeChanged { stopped.fulfill() }
        }
        calibrator.start(lyricTimes: [1, 5, 9], position: { 0 }, isPlaying: { true },
                         isRouteCurrent: { route.current })
        await fulfillment(of: [listening], timeout: 1)
        XCTAssertTrue(input.isRunning)
        route.current = false
        await fulfillment(of: [stopped], timeout: 1)
        XCTAssertFalse(input.isRunning)
        XCTAssertEqual(calibrator.state, .routeChanged)
    }

    func testWaitingWindowUsesCurrentlyAdjustedTimelinePosition() {
        let adjustedPosition = LyricCalibrationTimeline.adjustedPosition(
            playbackPosition: 10,
            currentTotalOffset: 4
        )

        XCTAssertEqual(adjustedPosition, 14, accuracy: 0.001)
        XCTAssertEqual(
            LyricOffsetAligner.lyricCount(
                inPlaybackWindow: adjustedPosition,
                duration: 8,
                lyricTimes: [9, 15, 18, 21, 30]
            ),
            3
        )
    }

    func testFocusedTimesCoverEntireSearchAroundCurrentOffset() {
        let focused = LyricCalibrationTimeline.focusedLyricTimes(
            [100.99, 101, 110, 121, 121.01],
            envelopeStartPlayback: 100,
            envelopeDuration: 14,
            currentTotalOffset: 4,
            searchRadius: 2.5,
            padding: 0.5
        )

        XCTAssertEqual(focused, [101, 110, 121])
    }

    func testFocusedTimesCollapseStackedTranslations() {
        let focused = LyricCalibrationTimeline.focusedLyricTimes(
            [101, 101.08, 101.16, 110, 110.1, 121],
            envelopeStartPlayback: 100,
            envelopeDuration: 14,
            currentTotalOffset: 4,
            searchRadius: 2.5,
            padding: 0.5
        )

        XCTAssertEqual(focused, [101, 110, 121])
    }

    func testAnalysisSearchIsCenteredOnCurrentTotalOffset() {
        let hop = 0.05
        let lyricTimes: [TimeInterval] = [8.2, 12.1, 17.7, 22.4, 27.8]
        let trueOffset: TimeInterval = 4
        var onset = [Float](repeating: 0, count: Int(30 / hop))
        for lyricTime in lyricTimes {
            let index = Int(((lyricTime - trueOffset) / hop).rounded())
            onset[index] = 1
        }

        let result = LyricCalibrationTimeline.bestOffset(
            onsetEnvelope: onset,
            hopSeconds: hop,
            envelopeStartPlayback: 0,
            lyricTimes: lyricTimes,
            currentTotalOffset: 3.5,
            searchRadius: 1
        )

        XCTAssertEqual(result?.offset ?? .nan, trueOffset, accuracy: 0.1)
    }

    func testPlaybackContinuityAcceptsNormalElapsedTime() {
        var continuity = LyricCalibrationPlaybackContinuity(
            position: 20,
            uptime: 100
        )

        XCTAssertTrue(continuity.observe(position: 20.1, uptime: 100.1))
        XCTAssertTrue(continuity.observe(position: 20.52, uptime: 100.5))
        XCTAssertTrue(continuity.observe(position: 21.03, uptime: 101.0))
    }

    func testPlaybackContinuityRejectsSingleSeek() {
        var continuity = LyricCalibrationPlaybackContinuity(
            position: 20,
            uptime: 100
        )

        XCTAssertTrue(continuity.observe(position: 20.1, uptime: 100.1))
        XCTAssertFalse(continuity.observe(position: 24.2, uptime: 100.2))
    }

    func testPlaybackContinuityRejectsSeekSmoothedAcrossSamples() {
        var continuity = LyricCalibrationPlaybackContinuity(
            position: 20,
            uptime: 100
        )

        XCTAssertTrue(continuity.observe(position: 20.3, uptime: 100.5))
        XCTAssertTrue(continuity.observe(position: 20.6, uptime: 101.0))
        XCTAssertFalse(continuity.observe(position: 20.9, uptime: 101.5))
    }

    func testPlaybackContinuityRejectsInvalidClockSample() {
        var continuity = LyricCalibrationPlaybackContinuity(
            position: 20,
            uptime: 100
        )

        XCTAssertFalse(continuity.observe(position: .nan, uptime: 100.1))
    }
}
