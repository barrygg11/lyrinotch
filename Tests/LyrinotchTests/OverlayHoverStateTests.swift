import XCTest
@testable import LyrinotchCore

final class OverlayHoverStateTests: XCTestCase {
    func testManualCollapseCancelsDwellUntilNextEntryEvenDuringExitGracePeriod() {
        var state = OverlayHoverState(mode: .dwell)
        XCTAssertNil(state.move(inside: true, at: 0))
        state.dismiss()
        XCTAssertNil(state.consumeTransition(at: 0.3))
        XCTAssertNil(state.move(inside: true, at: 0.4))
        XCTAssertNil(state.consumeTransition(at: 0.7))
        XCTAssertNil(state.move(inside: false, at: 1))
        XCTAssertNil(state.move(inside: true, at: 1.1))
        XCTAssertEqual(state.consumeTransition(at: 1.31), true)
    }

    func testDwellDoesNotRestartWhenPointerMovesWithinTarget() {
        var state = OverlayHoverState(mode: .dwell)
        XCTAssertNil(state.move(inside: true, at: 10))
        XCTAssertNil(state.move(inside: true, at: 10.15))
        XCTAssertNil(state.consumeTransition(at: 10.19))
        XCTAssertEqual(state.consumeTransition(at: 10.21), true)
        XCTAssertNil(state.consumeTransition(at: 11))
    }

    func testBriefPassThroughNeverExpands() {
        var state = OverlayHoverState(mode: .dwell)
        _ = state.move(inside: true, at: 0)
        _ = state.move(inside: false, at: 0.1)
        XCTAssertNil(state.consumeTransition(at: 0.21))
        XCTAssertEqual(state.consumeTransition(at: 0.46), false)
    }

    func testReentryCancelsDelayedCollapse() {
        var state = OverlayHoverState(mode: .immediate)
        XCTAssertEqual(state.move(inside: true, at: 0), true)
        XCTAssertNil(state.move(inside: false, at: 1))
        XCTAssertNil(state.consumeTransition(at: 1.3))
        XCTAssertEqual(state.move(inside: true, at: 1.31), true)
        XCTAssertNil(state.consumeTransition(at: 2))
    }

    func testClickModeOnlyOpensOnClickAndOutsideClickCancelsPendingWork() {
        var state = OverlayHoverState(mode: .click)
        XCTAssertNil(state.move(inside: true, at: 0))
        XCTAssertNil(state.consumeTransition(at: 1))
        XCTAssertTrue(state.click(inside: true))
        _ = state.move(inside: false, at: 2)
        XCTAssertFalse(state.click(inside: false))
        XCTAssertNil(state.consumeTransition(at: 3))
    }

    func testResetCancelsOldTransitionAndAllowsFreshEntry() {
        var state = OverlayHoverState(mode: .dwell)
        _ = state.move(inside: true, at: 1)
        state.reset(mode: .click)
        XCTAssertNil(state.consumeTransition(at: 2))
        XCTAssertNil(state.move(inside: true, at: 3))
        state.reset(mode: .dwell)
        _ = state.move(inside: true, at: 4)
        XCTAssertEqual(state.consumeTransition(at: 4.21), true)
    }
}
