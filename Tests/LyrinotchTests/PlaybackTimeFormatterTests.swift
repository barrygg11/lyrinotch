import XCTest
@testable import LyrinotchCore

final class PlaybackTimeFormatterTests: XCTestCase {
    func testRejectsInvalidOrUnrepresentableTimes() {
        for value in [1e300, Double(Int.max), .infinity, -.infinity, .nan, 86_401] {
            XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(value), "--:--")
            XCTAssertEqual(PlaybackTimeFormatter.minutesSecondsAndTenths(value), "--:--.-")
        }
        XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(nil), "--:--")
        XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(-1), "--:--")
    }

    func testPreservesNormalProgressAndTapSyncPrecision() {
        XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(125.75), "2:05")
        XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(86_400), "1440:00")
        XCTAssertEqual(PlaybackTimeFormatter.minutesSecondsAndTenths(125.75), "2:05.8")
        XCTAssertEqual(PlaybackTimeFormatter.minutesSecondsAndTenths(-1), "0:00.0")
    }
}
