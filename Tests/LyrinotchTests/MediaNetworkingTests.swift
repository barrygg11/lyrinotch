import Foundation
import XCTest
@testable import LyrinotchCore

final class MediaNetworkingTests: XCTestCase {
    func testDefaultMediaSessionDoesNotStoreResponsesCookiesOrCredentials() {
        let session = MediaNetworking.session
        XCTAssertFalse(session === URLSession.shared)
        let config = session.configuration
        XCTAssertNil(config.urlCache)
        XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(config.httpCookieAcceptPolicy, .never)
        XCTAssertNil(config.urlCredentialStorage)
    }

    func testAllMediaClientsUseThePrivateSessionByDefault() {
        let session = MediaNetworking.session
        XCTAssertTrue(ArtworkService().session === session)
        XCTAssertTrue(TranslationService.shared.session === session)
        XCTAssertTrue(LRCLIBClient().session === session)
        XCTAssertTrue(NetEaseLyricsClient().session === session)
        XCTAssertTrue(LyricsOvhClient().session === session)
    }

    func testAllMediaClientsHonorInjectedSessions() {
        let custom = URLSession(configuration: .ephemeral)
        defer { custom.invalidateAndCancel() }
        XCTAssertTrue(ArtworkService(session: custom).session === custom)
        XCTAssertTrue(TranslationService(session: custom).session === custom)
        XCTAssertTrue(LRCLIBClient(session: custom).session === custom)
        XCTAssertTrue(NetEaseLyricsClient(session: custom).session === custom)
        XCTAssertTrue(LyricsOvhClient(session: custom).session === custom)
    }
}
