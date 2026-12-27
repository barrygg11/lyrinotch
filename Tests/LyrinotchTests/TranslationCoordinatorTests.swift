import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class TranslationCoordinatorTests: XCTestCase {
    @MainActor
    func testRepeatedFramesShareOneRequestAndOnlyWarmNextDistinctLine() async {
        let lines = ["First", "  ", "First", "Next", "Later"].enumerated().map {
            LyricLine(time: Double($0.offset), text: $0.element)
        }
        let prefetched = expectation(description: "Next distinct line prefetched")
        var calls: [String] = []
        let coordinator = TranslationCoordinator { line, _ in
            calls.append(line)
            if line == "Next" { prefetched.fulfill() }
            return "Translated " + line
        }
        for _ in 0..<100 {
            coordinator.update(lines: lines, index: 0, target: "en", isAllowed: { true }, onChange: {})
        }
        await fulfillment(of: [prefetched], timeout: 2)
        XCTAssertEqual(calls, ["First", "Next"])
        XCTAssertEqual(coordinator.text(for: 0, target: "en"), "Translated First")
        XCTAssertNil(coordinator.text(for: 1, target: "en"))
        XCTAssertNil(coordinator.text(for: 0, target: "ja"))
        coordinator.cancel()
        XCTAssertNil(coordinator.current)
    }

    @MainActor
    func testLateResponseCannotReplaceNewLanguageOrWarmOldTarget() async {
        let lines = [LyricLine(time: 0, text: "First"), LyricLine(time: 1, text: "Next")]
        let started = expectation(description: "First translation is in flight")
        let returned = expectation(description: "Cancelled provider returns")
        let published = expectation(description: "New language published")
        let gate = AsyncStream<Void>.makeStream()
        var calls: [String] = []
        let coordinator = TranslationCoordinator { line, target in
            calls.append(target + line)
            if target == "ja" {
                started.fulfill()
                // Deliberately finish after cancellation.
                await Task.detached { for await _ in gate.stream {} }.value
                returned.fulfill()
            }
            return target
        }
        coordinator.update(lines: lines, index: 0, target: "ja", isAllowed: { true }) {
            XCTFail("A stale translation was published")
        }
        await fulfillment(of: [started], timeout: 2)
        coordinator.update(lines: lines, index: 0, target: "en", isAllowed: { true }) {
            published.fulfill()
        }
        await fulfillment(of: [published], timeout: 2)
        gate.continuation.finish()
        await fulfillment(of: [returned], timeout: 2)
        XCTAssertEqual(coordinator.current, "en")
        XCTAssertEqual(calls, ["jaFirst", "enFirst", "enNext"])
    }
}
