import XCTest
@testable import LyrinotchCore

final class OverlayUpdatePolicyTests: XCTestCase {
    func testWordUpdatesRespectLineBoundaryOffsetsAndFinalWord() {
        let timed = LRCParser.parse("[00:00]<00:00.50>A<00:04>B\n[00:03]C<00:03.25>D<00:04>E")
        func next(_ position: Double, enabled: Bool = true, playing: Bool = true, visible: Bool = true) -> Double? {
            OverlayUpdatePolicy.nextDelay(
                isPlaying: playing, isVisible: visible, mode: .collapsed,
                position: position, lines: timed, availability: .synced, highlightsWords: enabled
            )
        }
        XCTAssertEqual(next(-0.25), 0.75)
        XCTAssertEqual(next(0.5), 2.5)
        XCTAssertEqual(next(3), 0.25)
        XCTAssertEqual(next(3.25), 0.75)
        XCTAssertNil(next(4))
        XCTAssertEqual(next(0, enabled: false), 3)
        XCTAssertNil(next(3, enabled: false))
        XCTAssertNil(next(3, playing: false))
        XCTAssertNil(next(3, visible: false))
    }

    private let lines = [
        LyricLine(time: 0, text: "First"),
        LyricLine(time: 4.25, text: ""),
        LyricLine(time: 8.5, text: "Second")
    ]

    func testCollapsedSchedulesExactLineBoundaryAndExpandedKeepsSmoothProgress() {
        XCTAssertEqual(delay(at: 1.5), 2.75)
        XCTAssertEqual(delay(at: 1.5, mode: .expanded), 0.05)
        XCTAssertNil(delay(at: 10))
    }

    func testGapCountdownUsesFractionalTimestampRatherThanWholePlaybackSeconds() {
        XCTAssertEqual(delay(at: 4.25), 0.25)
        XCTAssertEqual(delay(at: 4.5), 1)
        XCTAssertEqual(delay(at: 8.4) ?? 0, 0.1, accuracy: 0.00001)
    }

    func testDesktopOnlySkipsInvisibleCountdownAndKeepsWordBoundary() {
        let fixture = LRCParser.parse("[00:30]<00:30>A<00:30.50>B")
        func next(_ position: Double) -> Double? {
            OverlayUpdatePolicy.nextDelay(
                isPlaying: true, isVisible: true, mode: .collapsed, position: position,
                lines: fixture, availability: .synced, showsCountdown: false
            )
        }
        XCTAssertEqual(next(0), 30)
        XCTAssertEqual(next(30), 0.5)
        XCTAssertNil(next(30.5))
    }

    func testNegativeOffsetDoesNotScheduleFromClampedPlayhead() {
        let delayed = OverlayUpdatePolicy.nextDelay(
            isPlaying: true, isVisible: true, mode: .collapsed,
            position: -2, lines: [LyricLine(time: 0, text: "First"), LyricLine(time: 5, text: "Next")],
            availability: .synced
        )
        XCTAssertEqual(delayed, 7)
    }

    func testPausedHiddenAndLoadingDoNotRunCollapsedTimer() {
        XCTAssertNil(delay(at: 1, playing: false))
        XCTAssertNil(delay(at: 1, visible: false))
        XCTAssertNil(OverlayUpdatePolicy.nextDelay(
            isPlaying: true, isVisible: true, mode: .collapsed,
            position: 1, lines: lines, availability: .synced, isLoading: true
        ))
        XCTAssertNil(OverlayUpdatePolicy.nextDelay(
            isPlaying: true, isVisible: true, mode: .collapsed,
            position: 1, lines: lines, availability: .instrumental
        ))
    }

    func testOneMinuteDisplayTimerBudget() {
        let fixture = stride(from: 0.0, through: 60.0, by: 5).map {
            LyricLine(time: $0, text: "Fixture \($0)")
        }
        for (name, mode, playing, visible, expected) in [
            ("collapsed", IslandMode.collapsed, true, true, 12),
            ("expanded", IslandMode.expanded, true, true, 1_200),
            ("paused", IslandMode.collapsed, false, true, 0),
            ("hidden", IslandMode.collapsed, true, false, 0)
        ] {
            var elapsed = 0.0
            var fires = 0
            while let delay = OverlayUpdatePolicy.nextDelay(
                isPlaying: playing, isVisible: visible, mode: mode,
                position: elapsed, lines: fixture, availability: .synced
            ), elapsed + delay <= 60.000001 {
                elapsed += delay
                fires += 1
            }
            XCTAssertEqual(fires, expected, name)
            print("DISPLAY_BUDGET scenario=\(name) simulated_seconds=60 old_timer_fires=1200 new_timer_fires=\(fires)")
        }
    }

    private func delay(
        at position: Double, mode: IslandMode = .collapsed,
        playing: Bool = true, visible: Bool = true
    ) -> Double? {
        OverlayUpdatePolicy.nextDelay(
            isPlaying: playing, isVisible: visible, mode: mode,
            position: position, lines: lines, availability: .synced
        )
    }
}
