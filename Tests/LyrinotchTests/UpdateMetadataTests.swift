import Foundation
import XCTest
@testable import Lyrinotch

private final class UpdateMetadataURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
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
