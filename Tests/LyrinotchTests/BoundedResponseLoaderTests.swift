import XCTest
@testable import LyrinotchCore

private final class BoundedResponseBodyStore: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()
    private var redirect: String?
    private var urls: [URL] = []

    func configure(body: Data, redirect: String? = nil) {
        lock.withLock {
            value = body
            self.redirect = redirect
            urls = []
        }
    }

    func record(_ url: URL) -> (body: Data, redirect: String?) {
        lock.withLock {
            urls.append(url)
            return (value, redirect)
        }
    }

    var requestedURLs: [URL] { lock.withLock { urls } }
}

private final class BoundedResponseURLProtocol: URLProtocol, @unchecked Sendable {
    static let store = BoundedResponseBodyStore()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let state = Self.store.record(request.url!)
        if let location = state.redirect,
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
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: state.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class BoundedResponseLoaderTests: XCTestCase {
    func testRejectsBodyAfterMaximumBytes() async throws {
        BoundedResponseURLProtocol.store.configure(body: Data(repeating: 0x41, count: 33))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedResponseURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        do {
            _ = try await BoundedResponseLoader.data(
                for: URLRequest(url: URL(string: "https://example.com/data")!),
                in: session,
                maximumBytes: 32
            )
            XCTFail("Expected bounded loader to reject oversized body")
        } catch let error as BoundedResponseError {
            XCTAssertEqual(error, .responseTooLarge(maximumBytes: 32))
        }
    }

    func testAcceptsBodyAtMaximumBytes() async throws {
        BoundedResponseURLProtocol.store.configure(body: Data(repeating: 0x41, count: 32))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedResponseURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let result = try await BoundedResponseLoader.data(
            for: URLRequest(url: URL(string: "https://example.com/data")!),
            in: session,
            maximumBytes: 32
        )

        XCTAssertEqual(result.data.count, 32)
        XCTAssertEqual(result.response.statusCode, 200)
    }

    func testRejectsCrossOriginAndDowngradeRedirectsByDefault() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedResponseURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        for target in ["https://evil.example/data", "http://example.com/data"] {
            BoundedResponseURLProtocol.store.configure(body: Data("ok".utf8), redirect: target)
            do {
                _ = try await BoundedResponseLoader.data(
                    for: URLRequest(url: URL(string: "https://example.com/data")!),
                    in: session,
                    maximumBytes: 64
                )
                XCTFail("Expected untrustedRedirect for \(target)")
            } catch let error as BoundedResponseError {
                XCTAssertEqual(error, .untrustedRedirect)
            }
            XCTAssertEqual(
                BoundedResponseURLProtocol.store.requestedURLs.map(\.absoluteString),
                ["https://example.com/data"]
            )
        }
    }

    func testAllowsSameOriginHTTPSRedirectByDefault() async throws {
        BoundedResponseURLProtocol.store.configure(
            body: Data("ok".utf8),
            redirect: "https://example.com/v2/data"
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedResponseURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let result = try await BoundedResponseLoader.data(
            for: URLRequest(url: URL(string: "https://example.com/data")!),
            in: session,
            maximumBytes: 64
        )

        XCTAssertEqual(result.data, Data("ok".utf8))
        XCTAssertEqual(result.response.url?.absoluteString, "https://example.com/v2/data")
    }
}
