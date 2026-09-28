import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class SettingsPresentationTests: XCTestCase {
    func testTimingDescriptionMatchesActualOffsetDirection() {
        let previous = L10n.current
        defer { L10n.apply(previous) }
        L10n.apply(.english)
        XCTAssertEqual(LyricTimingFormatter.description(seconds: 0.5), "0.5 s earlier")
        XCTAssertEqual(LyricTimingFormatter.description(seconds: -1.5), "1.5 s later")
        XCTAssertEqual(LyricTimingFormatter.description(seconds: 0), "No adjustment")
        XCTAssertEqual(LyricTimingFormatter.description(seconds: -0.01), "No adjustment")
    }

    @MainActor
    func testPlayerStatusUsesActualSourceRatherThanPreference() {
        let previous = L10n.current
        defer { L10n.apply(previous) }
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        model.setPreferredLanguage(.english)
        model.preferences.playerSelectionPreference = .appleMusic
        var track = Track.empty
        track.name = "Example"
        track.isPlaying = true
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track, source: .spotify)
        XCTAssertEqual(model.currentPlayerStatusText, "Spotify · Playing")
        track.isPlaying = false
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track, source: .spotify)
        XCTAssertEqual(model.currentPlayerStatusText, "Spotify · Paused")
        model.nowPlaying = .playerNotRunning
        XCTAssertEqual(model.currentPlayerStatusText, "No player running")
        model.nowPlaying = NowPlayingSnapshot(availability: .error, source: .spotify)
        XCTAssertEqual(model.currentPlayerStatusText, "Spotify · Unable to read playback")
    }
}
