import XCTest
@testable import Lyrinotch

final class OverlayUpdateSchedulerTests: XCTestCase {
    @MainActor
    func testCancellationAndReplacementDoNotFireStaleCallbacks() async throws {
        let scheduler = OverlayUpdateScheduler()
        scheduler.schedule(after: 0.02) { XCTFail("Replaced timer fired") }
        let fired = expectation(description: "Replacement fired")
        scheduler.schedule(after: 0.01) { fired.fulfill() }
        await fulfillment(of: [fired], timeout: 1)
        XCTAssertFalse(scheduler.isScheduled)

        scheduler.schedule(after: 0.01) { XCTFail("Hidden timer fired") }
        scheduler.schedule(after: nil) { XCTFail("No deadline must not run") }
        XCTAssertFalse(scheduler.isScheduled)
        try await Task.sleep(for: .milliseconds(40))
    }

    @MainActor
    func testCallbackCanScheduleNextBoundaryAndCancelForPause() async {
        let scheduler = OverlayUpdateScheduler()
        let finished = expectation(description: "Next boundary")
        scheduler.schedule(after: 0.01) {
            scheduler.schedule(after: 0.01) {
                scheduler.cancel()
                finished.fulfill()
            }
        }
        await fulfillment(of: [finished], timeout: 1)
        XCTAssertFalse(scheduler.isScheduled)
    }
}
