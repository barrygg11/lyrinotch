import Foundation
import XCTest
@testable import Lyrinotch

private final class UpdateMetadataURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var redirectLocation: String?
    nonisolated(unsafe) static var requestedURLs: [URL] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let url = request.url {
            Self.requestedURLs.append(url)
        }
        if let location = Self.redirectLocation,
           let target = URL(string: location),
           request.url != target
        {
            let redirect = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: nil,
                headerFields: ["Location": location]
            )!
            client?.urlProtocol(
                self,
                wasRedirectedTo: URLRequest(url: target),
                redirectResponse: redirect
            )
            return
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class UpdateMetadataTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UpdateMetadataURLProtocol.redirectLocation = nil
        UpdateMetadataURLProtocol.requestedURLs = []
    }

    func testDefaultMetadataSessionIsEphemeralWithoutPersistentStorage() {
        let session = UpdateChecker.defaultMetadataSession
        XCTAssertFalse(session === URLSession.shared)
        let config = session.configuration
        XCTAssertNil(config.urlCache)
        XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(config.httpCookieAcceptPolicy, .never)
        XCTAssertNil(config.urlCredentialStorage)
    }

    func testRejectsMetadataRedirectToUntrustedHost() async {
        UpdateMetadataURLProtocol.body = Data(#"{"tag_name":"v999.0.0"}"#.utf8)
        UpdateMetadataURLProtocol.redirectLocation = "https://evil.example/releases/latest"
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        guard case .failed = await UpdateChecker.checkForUpdates(session: session) else {
            return XCTFail("Expected untrusted metadata redirect to fail")
        }
        XCTAssertEqual(UpdateMetadataURLProtocol.requestedURLs.count, 1)
        XCTAssertEqual(UpdateMetadataURLProtocol.requestedURLs.first?.host, "api.github.com")
    }
    func testUntrustedReleasePageFallsBackToCanonicalRepositoryPage() async throws {
        for page in ["file:///Applications/Calculator.app", "https://github.com.evil.test/releases/latest"] {
            let result = try await check(["tag_name": "v999.0.0", "html_url": page])
            guard case .updateAvailable(_, _, let url, _) = result else {
                return XCTFail("Expected a valid update with a safe fallback: \(result)")
            }
            XCTAssertEqual(url.absoluteString, "https://github.com/barrygg11/lyrinotch/releases/latest")
        }
    }

    func testTrustedPageAndAssetRemainAvailable() async throws {
        let page = "https://github.com/barrygg11/lyrinotch/releases/tag/v999.0.0"
        let asset = "https://github.com/barrygg11/lyrinotch/releases/download/v999.0.0/Lyrinotch.dmg"
        let result = try await check([
            "tag_name": "v999.0.0", "html_url": page,
            "assets": [["name": "Lyrinotch.dmg", "browser_download_url": asset]]
        ])
        guard case .updateAvailable(_, _, let url, let download) = result else {
            return XCTFail("Expected update: \(result)")
        }
        XCTAssertEqual(url.absoluteString, page)
        XCTAssertEqual(download?.url.absoluteString, asset)
    }

    func testRejectsOversizedChunkedMetadata() async {
        UpdateMetadataURLProtocol.body = Data(repeating: 0x41, count: UpdateChecker.maximumMetadataBytes + 1)
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        guard case .failed = await UpdateChecker.checkForUpdates(session: session) else {
            return XCTFail("Expected metadata byte limit")
        }
    }

    func testRejectsTooManyAssets() async throws {
        let asset = ["name": "dummy", "browser_download_url": "https://example.test/file"]
        let result = try await check([
            "tag_name": "v999.0.0", "assets": Array(repeating: asset, count: UpdateChecker.maximumReleaseAssets + 1)
        ])
        guard case .failed = result else { return XCTFail("Expected asset count limit") }
    }

    func testExternalOpenRejectsUntrustedSchemeWithoutOpeningAnything() throws {
        XCTAssertFalse(UpdateChecker.openReleasePage(try XCTUnwrap(URL(string: "file:///tmp/dummy.app"))))
    }

    private func check(_ object: [String: Any]) async throws -> UpdateChecker.Outcome {
        UpdateMetadataURLProtocol.body = try JSONSerialization.data(withJSONObject: object)
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        return await UpdateChecker.checkForUpdates(session: session)
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateMetadataURLProtocol.self]
        return URLSession(configuration: config)
    }
}
