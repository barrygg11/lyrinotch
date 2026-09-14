import XCTest
@testable import LyrinotchCore

final class PlayerPayloadSafetyTests: XCTestCase {
    func testInjectedMetadataCannotShiftNumericFields() {
        let sep = "\u{001e}"
        let payload = ["OK", "playing", "id", "Song\(sep)Artist\(sep)Album\(sep)1e300\(sep)0",
                       "Actual Artist", "Actual Album", "240", "10", "1786410000"].joined(separator: sep)
        XCTAssertEqual(MusicNowPlayingParser.parse(payload).availability, .error)
        XCTAssertEqual(SpotifyNowPlayingParser.parse(payload).availability, .error)
    }

    func testUnrepresentableAndInvalidTimesBecomeUnknown() {
        for value in ["1e300", "nan", "inf", "-1"] {
            let payload = ["OK", "playing", "id", "Song", "Artist", "Album", value, value]
                .joined(separator: "\u{001e}")
            for snapshot in [MusicNowPlayingParser.parse(payload), SpotifyNowPlayingParser.parse(payload)] {
                XCTAssertNil(snapshot.track.duration, value)
                XCTAssertNil(snapshot.track.position, value)
            }
        }
    }

    func testSeparatorInEachTextFieldRejectsTimestampedPayload() {
        let sep = "\u{001e}"
        for index in 2...5 {
            var fields = ["OK", "playing", "id", "Song", "Artist", "Album", "240", "10", "1786410000"]
            fields[index] += sep + "1e300"
            let payload = fields.joined(separator: sep)
            XCTAssertEqual(MusicNowPlayingParser.parse(payload).availability, .error)
            XCTAssertEqual(SpotifyNowPlayingParser.parse(payload).availability, .error)
        }
    }

    func testTimeBoundsApplyAfterPlayerUnitConversion() {
        for seconds in [86_400.0, 86_400.1] {
            let music = ["OK", "playing", "id", "Song", "Artist", "Album", "\(seconds)", "\(seconds)"]
                .joined(separator: "\u{001e}")
            let spotify = ["OK", "playing", "id", "Song", "Artist", "Album", "\(seconds * 1000)", "\(seconds)"]
                .joined(separator: "\u{001e}")
            for snapshot in [MusicNowPlayingParser.parse(music), SpotifyNowPlayingParser.parse(spotify)] {
                XCTAssertEqual(snapshot.track.duration, seconds <= 86_400 ? seconds : nil)
                XCTAssertEqual(snapshot.track.position, seconds <= 86_400 ? seconds : nil)
            }
        }
    }

    func testAmbiguousLegacyPayloadStillCannotSupplyUnsafeDisplayTimes() {
        // An external legacy serializer can produce nine fields after one
        // injected separator. Built-in serializers reject it before joining;
        // numeric validation must still protect callers using legacy output.
        let sep = "\u{001e}"
        let payload = ["OK", "playing", "id", "Song\(sep)Injected Artist", "Actual Artist", "1e300", "1e300", "10"]
            .joined(separator: sep)
        for snapshot in [MusicNowPlayingParser.parse(payload), SpotifyNowPlayingParser.parse(payload)] {
            XCTAssertNil(snapshot.track.duration)
            XCTAssertNil(snapshot.track.position)
            XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(snapshot.track.duration), "--:--")
            XCTAssertEqual(PlaybackTimeFormatter.minutesSeconds(snapshot.track.position), "--:--")
        }
    }

    func testLegacyAndTimestampedPayloadsPreserveOrdinaryTimes() {
        for timestamp in [[], ["1786410000.5"]] {
            let music = (["OK", "playing", "id", "Song", "Artist", "Album", "240.5", "10.25"] + timestamp)
                .joined(separator: "\u{001e}")
            let spotify = (["OK", "playing", "id", "Song", "Artist", "Album", "240500", "10.25"] + timestamp)
                .joined(separator: "\u{001e}")
            for snapshot in [MusicNowPlayingParser.parse(music), SpotifyNowPlayingParser.parse(spotify)] {
                XCTAssertEqual(snapshot.availability, .ready)
                XCTAssertEqual(snapshot.track.duration, 240.5)
                XCTAssertEqual(snapshot.track.position, 10.25)
            }
        }
    }
}
