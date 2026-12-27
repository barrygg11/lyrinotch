import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class LyricsRecoveryGuidanceTests: XCTestCase {
    func testUnavailablePlayerAndLoadingDoNotOfferLyricsRepairs() {
        for availability: NowPlayingAvailability in [.playerNotRunning, .noTrack, .error] {
            let guidance = LyricsRecoveryGuidance(
                playerAvailability: availability, isLoading: false,
                lyricsAvailability: .error, canStartTapSync: true
            )
            XCTAssertTrue(guidance.actions.isEmpty)
            XCTAssertFalse(guidance.allowsAdvancedTools)
        }
        let loading = LyricsRecoveryGuidance(
            playerAvailability: .ready, isLoading: true,
            lyricsAvailability: .plain, canStartTapSync: true
        )
        XCTAssertTrue(loading.actions.isEmpty)
        XCTAssertFalse(loading.allowsAdvancedTools)
    }

    func testMissingOrFailedLyricsOfferSearchRetryAndImport() {
        for availability: LyricsAvailability in [.notFound, .skipped] {
            let guidance = LyricsRecoveryGuidance(
                playerAvailability: .ready, isLoading: false,
                lyricsAvailability: availability, canStartTapSync: false
            )
            XCTAssertEqual(guidance.actions, [.search, .retry, .importLRC])
            XCTAssertTrue(guidance.allowsAdvancedTools)
        }
    }

    func testFailedLookupOffersRetryFirst() {
        let guidance = LyricsRecoveryGuidance(
            playerAvailability: .ready, isLoading: false,
            lyricsAvailability: .error, canStartTapSync: false
        )
        XCTAssertEqual(guidance.actions, [.retry, .search, .importLRC])
    }

    func testPlainLyricsOfferTapSyncOnlyWhenItCanStart() {
        let plain = LyricsRecoveryGuidance(
            playerAvailability: .ready, isLoading: false,
            lyricsAvailability: .plain, canStartTapSync: true
        )
        XCTAssertEqual(plain.actions, [.tapSync, .search])
        let emptyPlain = LyricsRecoveryGuidance(
            playerAvailability: .ready, isLoading: false,
            lyricsAvailability: .plain, canStartTapSync: false
        )
        XCTAssertEqual(emptyPlain.actions, [.search, .retry, .importLRC])
    }
}
