import XCTest
@testable import LyrinotchCore

private final class TranslationURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responseData = Data()
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var requestCount = 0
    nonisolated(unsafe) static var lastRequestURL: URL?
    private static let lock = NSLock()
    nonisolated(unsafe) static var holdResponses = false
    nonisolated(unsafe) private static var heldResponse: TranslationURLProtocol?

    static var hasHeldResponse: Bool { lock.withLock { heldResponse != nil } }

    static func resumeResponse() {
        let held = lock.withLock { () -> TranslationURLProtocol? in
            holdResponses = false
            let held = heldResponse
            heldResponse = nil
            return held
        }
        held?.finishLoading()
    }

    static func reset() {
        lock.withLock {
            responseData = Data(#"{"responseData":{"translatedText":"你好"}}"#.utf8)
            statusCode = 200
            requestCount = 0
            lastRequestURL = nil
            holdResponses = false
            heldResponse = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let held = Self.lock.withLock {
            Self.requestCount += 1
            Self.lastRequestURL = request.url
            if Self.holdResponses {
                Self.heldResponse = self
                return true
            }
            return false
        }
        if !held { finishLoading() }
    }

    private func finishLoading() {
        let snapshot = Self.lock.withLock { (Self.responseData, Self.statusCode) }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: snapshot.1,
            httpVersion: nil,
            headerFields: [
                "Content-Type": "application/json",
                "Content-Length": String(snapshot.0.count)
            ]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: snapshot.0)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class TranslationServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TranslationURLProtocol.reset()
    }

    func testPrecancelledRequestStopsBeforeTransport() async throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://example.invalid/example")))
        let session = makeSession()
        let load = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await BoundedResponseLoader.data(for: request, in: session, maximumBytes: 512)
        }
        do {
            _ = try await load.value
            XCTFail("The cancelled task reached the transport")
        } catch is CancellationError {}
        XCTAssertEqual(TranslationURLProtocol.requestCount, 0)
    }

    func testTranslationUsesExpectedHTTPSQuery() async {
        let service = TranslationService(session: makeSession())

        let translated = await service.translate("Hello world", to: "zh-TW")

        XCTAssertEqual(translated, "你好")
        let components = TranslationURLProtocol.lastRequestURL
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(components?.scheme, "https")
        XCTAssertEqual(queryValue("q", in: components), "Hello world")
        XCTAssertEqual(queryValue("langpair", in: components), "en|zh-TW")
    }

    func testKoreanLyricsUseKoreanSourceForEnglishAndTraditionalChinese() async {
        let service = TranslationService(session: makeSession())
        for (target, expected) in [("en", "Hello"), ("zh-TW", "你好")] {
            TranslationURLProtocol.responseData = Data(#"{"responseData":{"translatedText":"\#(expected)"}}"#.utf8)

            let translated = await service.translate("안녕하세요", to: target)

            XCTAssertEqual(translated, expected)
            let components = TranslationURLProtocol.lastRequestURL
                .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            XCTAssertEqual(queryValue("langpair", in: components), "ko|\(target)")
        }
        XCTAssertEqual(TranslationURLProtocol.requestCount, 2)
    }

    func testCacheCanBeExplicitlyCleared() async {
        let service = TranslationService(session: makeSession())

        _ = await service.translate("Hello world", to: "zh-TW")
        _ = await service.translate("Hello world", to: "zh-TW")
        XCTAssertEqual(TranslationURLProtocol.requestCount, 1)

        await service.clearCache()
        _ = await service.translate("Hello world", to: "zh-TW")
        XCTAssertEqual(TranslationURLProtocol.requestCount, 2)
    }

    func testSameLanguageAndInvalidTargetDoNotSendLyrics() async {
        let service = TranslationService(session: makeSession())

        let sameLanguage = await service.translate("中文歌詞", to: "zh-TW")
        let invalidTarget = await service.translate("Private lyric", to: "en|zh-TW")

        XCTAssertNil(sameLanguage)
        XCTAssertNil(invalidTarget)
        XCTAssertEqual(TranslationURLProtocol.requestCount, 0)
    }

    func testOversizedResponseIsRejected() async {
        TranslationURLProtocol.responseData = Data(repeating: 0x41, count: 64)
        let service = TranslationService(
            session: makeSession(),
            maximumResponseBytes: 32
        )

        let translated = await service.translate("Hello world", to: "zh-TW")

        XCTAssertNil(translated)
    }

    func testCacheEvictsOnlyLeastRecentlyUsedTranslation() async {
        let service = TranslationService(session: makeSession(), maximumCacheEntries: 2)
        for line in ["Line A", "Line B", "Line A", "Line C", "Line A", "Line C"] {
            let translated = await service.translate(line, to: "zh-TW")
            XCTAssertEqual(translated, "你好")
        }
        XCTAssertEqual(TranslationURLProtocol.requestCount, 3)
        _ = await service.translate("Line B", to: "zh-TW")
        XCTAssertEqual(TranslationURLProtocol.requestCount, 4)
    }

    func testClearingCacheDiscardsTranslationAlreadyInFlight() async {
        TranslationURLProtocol.holdResponses = true
        let service = TranslationService(session: makeSession())
        let pending = Task { await service.translate("Hello world", to: "zh-TW") }
        for _ in 0..<10_000 {
            if TranslationURLProtocol.hasHeldResponse { break }
            await Task.yield()
        }
        XCTAssertTrue(TranslationURLProtocol.hasHeldResponse)
        await service.clearCache()
        TranslationURLProtocol.resumeResponse()
        let discarded = await pending.value
        XCTAssertNil(discarded)
        let replacement = await service.translate("Hello world", to: "zh-TW")
        XCTAssertEqual(replacement, "你好")
        XCTAssertEqual(TranslationURLProtocol.requestCount, 2)
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func queryValue(
        _ name: String,
        in components: URLComponents?
    ) -> String? {
        components?.queryItems?.first(where: { $0.name == name })?.value
    }
}
