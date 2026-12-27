import XCTest
@testable import LyrinotchCore

final class NotchOverlayLyricsAvailabilityTests: XCTestCase {
    @MainActor
    func testPlainTimelineCanDisplayWithoutBeingPromotedToSynced() {
        XCTAssertTrue(NotchOverlayView.supportsTimelineDisplay(.plain))
        XCTAssertTrue(NotchOverlayView.supportsTimelineDisplay(.synced))
        XCTAssertFalse(NotchOverlayView.supportsTimelineDisplay(.instrumental))
        XCTAssertFalse(NotchOverlayView.supportsTimelineDisplay(.notFound))
    }

    @MainActor
    func testPlaybackProgressUsesTheUncorrectedPlayerTime() {
        let track = Track(id: "test", name: "Track", artist: "Artist", album: nil,
                          duration: 100, position: 20, isPlaying: true)
        let view = NotchOverlayView(track: track, lines: [], position: 25)
        XCTAssertEqual(view.playbackPosition, 20)
    }
}
