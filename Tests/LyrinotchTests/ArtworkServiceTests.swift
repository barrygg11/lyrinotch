import AppKit
import Darwin
import ImageIO
import XCTest
@testable import LyrinotchCore

private struct ArtworkURLExecutor: AppleScriptExecuting {
    var output: String
    func run(script: String) async throws -> String {
        _ = script
        return output
    }
}

private final class ArtworkURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var mimeType = "image/png"
    nonisolated(unsafe) static var data = Data()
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
            url: request.url!,
            statusCode: Self.statusCode,
            httpVersion: nil,
            headerFields: [
                "Content-Type": Self.mimeType,
                "Content-Length": String(Self.data.count)
            ]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ArtworkServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ArtworkURLProtocol.statusCode = 200
        ArtworkURLProtocol.mimeType = "image/png"
        ArtworkURLProtocol.data = Self.onePixelPNG
        ArtworkURLProtocol.redirectLocation = nil
        ArtworkURLProtocol.requestedURLs = []
    }

    @MainActor
    func testRejectsNonHTTPSArtworkURLBeforeNetworkRequest() async {
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: "http://i.scdn.co/image/art.png"),
            session: makeSession()
        )

        let image = await service.image(for: makeTrack(), source: .spotify)

        XCTAssertNil(image)
        XCTAssertTrue(ArtworkURLProtocol.requestedURLs.isEmpty)
    }

    @MainActor
    func testRejectsUntrustedArtworkHostsAuthorityAndPortsBeforeNetworkRequest() async {
        let untrustedURLs = [
            "https://example.test/art.png",
            "https://127.0.0.1/art.png",
            "https://localhost/art.png",
            "https://evil.scdn.co.attacker.test/art.png",
            "https://evilscdn.co/art.png",
            "https://user:pass@i.scdn.co/image/art.png",
            "https://i.scdn.co:8443/image/art.png"
        ]
        for (index, raw) in untrustedURLs.enumerated() {
            let service = ArtworkService(
                executor: ArtworkURLExecutor(output: raw),
                session: makeSession()
            )
            let image = await service.image(for: makeTrack(id: "untrusted-\(index)"), source: .spotify)
            XCTAssertNil(image, "Expected rejection for \(raw)")
        }
        XCTAssertTrue(ArtworkURLProtocol.requestedURLs.isEmpty)
    }

    func testAcceptsSpotifyArtworkCDNSubdomains() throws {
        for raw in [
            "https://i.scdn.co/image/abc123",
            "https://mosaic.scdn.co/640/abc123",
            "https://image-cdn-ak.spotifycdn.com/image/abc123",
            "https://i.scdn.co:443/image/abc123"
        ] {
            XCTAssertTrue(ArtworkService.isTrustedSpotifyArtworkURL(try XCTUnwrap(URL(string: raw))), raw)
        }
    }

    @MainActor
    func testRejectsArtworkRedirectToUntrustedHost() async {
        ArtworkURLProtocol.redirectLocation = "https://evil.example/art.png"
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession()
        )

        let image = await service.image(for: makeTrack(id: "redirect-untrusted"), source: .spotify)

        XCTAssertNil(image)
        XCTAssertEqual(ArtworkURLProtocol.requestedURLs.map(\.absoluteString), ["https://i.scdn.co/image/art.png"])
    }

    @MainActor
    func testAllowsArtworkRedirectBetweenTrustedSpotifyCDNHosts() async {
        ArtworkURLProtocol.redirectLocation = "https://image-cdn-ak.spotifycdn.com/image/art.png"
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession()
        )

        let image = await service.image(for: makeTrack(id: "redirect-trusted"), source: .spotify)

        XCTAssertNotNil(image)
        XCTAssertEqual(
            ArtworkURLProtocol.requestedURLs.map(\.absoluteString),
            ["https://i.scdn.co/image/art.png", "https://image-cdn-ak.spotifycdn.com/image/art.png"]
        )
    }

    @MainActor
    func testRejectsNonImageAndOversizedArtworkResponses() async {
        ArtworkURLProtocol.mimeType = "text/html"
        var service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession()
        )
        let wrongType = await service.image(
            for: makeTrack(id: "wrong-type"),
            source: .spotify
        )
        XCTAssertNil(wrongType)

        ArtworkURLProtocol.mimeType = "image/png"
        ArtworkURLProtocol.data = Data(repeating: 0, count: 128)
        service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession(),
            maximumArtworkBytes: 64
        )
        let tooLarge = await service.image(
            for: makeTrack(id: "too-large"),
            source: .spotify
        )
        XCTAssertNil(tooLarge)
    }

    @MainActor
    func testAcceptsSmallHTTPSImage() async {
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession()
        )

        let image = await service.image(for: makeTrack(), source: .spotify)
        XCTAssertNotNil(image)
    }

    @MainActor
    func testRejectsImageWhoseDecodedPixelCountExceedsLimit() async {
        ArtworkURLProtocol.data = Self.twoByTwoPNG
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.png"),
            session: makeSession(),
            maximumArtworkPixels: 3
        )

        let image = await service.image(for: makeTrack(id: "large-pixels"), source: .spotify)

        XCTAssertNil(image)
    }

    @MainActor
    func testMusicArtworkUsesTheSamePixelLimitAndCleansTemporaryFile() async throws {
        let temporaryItems = FileManager.default.temporaryDirectory
            .appendingPathComponent("TemporaryItems", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryItems,
            withIntermediateDirectories: true
        )
        let url = temporaryItems.appendingPathComponent(
            "lyrinotch-music-art-\(UUID().uuidString).img"
        )
        try Self.twoByTwoPNG.write(to: url, options: .atomic)
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: url.path),
            session: makeSession(),
            maximumArtworkPixels: 3
        )

        let image = await service.image(
            for: makeTrack(id: "music-large-pixels", source: .appleMusic),
            source: .appleMusic
        )

        XCTAssertNil(image)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testMusicArtworkAcceptsRegularFileAndRejectsSymlinkAndFIFO() async throws {
        let root = FileManager.default.temporaryDirectory
        let target = root.appendingPathComponent("lyrinotch-music-art-\(UUID()).img")
        let link = root.appendingPathComponent("lyrinotch-music-art-\(UUID()).img")
        let fifo = root.appendingPathComponent("lyrinotch-music-art-\(UUID()).img")
        defer {
            for url in [target, link, fifo] { try? FileManager.default.removeItem(at: url) }
        }
        try Self.onePixelPNG.write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        for url in [link, fifo] {
            let service = ArtworkService(executor: ArtworkURLExecutor(output: url.path), session: makeSession())
            let rejected = await service.image(for: makeTrack(source: .appleMusic), source: .appleMusic)
            XCTAssertNil(rejected)
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        }
        let service = ArtworkService(executor: ArtworkURLExecutor(output: target.path), session: makeSession())
        let accepted = await service.image(for: makeTrack(source: .appleMusic), source: .appleMusic)
        XCTAssertNotNil(accepted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    @MainActor
    func testRejectsMultiFrameImageContainer() async throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(Self.onePixelPNG as CFData, nil))
        let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 2, nil))
        CGImageDestinationAddImage(destination, frame, nil)
        CGImageDestinationAddImage(destination, frame, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        ArtworkURLProtocol.mimeType = "image/gif"
        ArtworkURLProtocol.data = data as Data
        let service = ArtworkService(executor: ArtworkURLExecutor(output: "https://i.scdn.co/image/art.gif"), session: makeSession())
        let image = await service.image(for: makeTrack(), source: .spotify)
        XCTAssertNil(image)
    }

    @MainActor
    func testMusicArtworkRejectsAndCleansOversizedRegularFile() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrinotch-music-art-\(UUID()).img")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 0, count: 65).write(to: url)
        let service = ArtworkService(
            executor: ArtworkURLExecutor(output: url.path), session: makeSession(), maximumArtworkBytes: 64
        )
        let image = await service.image(for: makeTrack(source: .appleMusic), source: .appleMusic)
        XCTAssertNil(image)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testCacheEvictsLeastRecentlyUsedArtwork() async {
        let executor = CountingArtworkExecutor()
        let service = ArtworkService(executor: executor, session: makeSession(), maximumCacheEntries: 2)
        for id in ["a", "b", "a", "c", "a", "b"] {
            let image = await service.image(for: makeTrack(id: id), source: .spotify)
            XCTAssertNotNil(image)
        }
        let count = await executor.count
        XCTAssertEqual(count, 4, "Recently accessed artwork must survive eviction")
    }

    @MainActor
    func testArtworkCacheAlsoEnforcesTotalByteBudget() async {
        let executor = CountingArtworkExecutor()
        let service = ArtworkService(
            executor: executor, session: makeSession(), maximumCacheEntries: 10,
            maximumCacheBytes: Self.onePixelPNG.count * 2
        )
        for id in ["a", "b", "a", "c", "a", "b"] {
            _ = await service.image(for: makeTrack(id: id), source: .spotify)
        }
        let count = await executor.count
        XCTAssertEqual(count, 4)
    }

    @MainActor
    func testArtworkLargerThanCacheBudgetStillDisplaysWithoutBeingCached() async {
        let executor = CountingArtworkExecutor()
        let service = ArtworkService(
            executor: executor, session: makeSession(), maximumCacheBytes: Self.onePixelPNG.count - 1
        )
        for _ in 0..<2 {
            let image = await service.image(for: makeTrack(), source: .spotify)
            XCTAssertNotNil(image)
        }
        let count = await executor.count
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testAlreadyCancelledRequestDoesNotStartArtworkFetch() async {
        let executor = CountingArtworkExecutor()
        let service = ArtworkService(executor: executor, session: makeSession())
        let track = makeTrack()
        let task = Task { await service.image(for: track, source: .spotify) }
        task.cancel()
        let image = await task.value
        XCTAssertNil(image)
        let count = await executor.count
        XCTAssertEqual(count, 0)
    }

    @MainActor
    func testConcurrentRequestsShareArtworkDownload() async {
        let executor = CountingArtworkExecutor(suspendFirst: true)
        let service = ArtworkService(executor: executor, session: makeSession())
        let track = makeTrack()
        let first = Task { await service.image(for: track, source: .spotify) }
        await executor.waitUntilSuspended()
        let second = Task { await service.image(for: track, source: .spotify) }
        for _ in 0..<100 { await Task.yield() }
        await executor.resume()
        let firstImage = await first.value
        let secondImage = await second.value
        XCTAssertNotNil(firstImage)
        XCTAssertNotNil(secondImage)
        let count = await executor.count
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testClearCacheDiscardsPendingArtworkAndAllowsReplacement() async {
        let executor = CountingArtworkExecutor(suspendFirst: true)
        let service = ArtworkService(executor: executor, session: makeSession())
        let track = makeTrack()
        let first = Task { await service.image(for: track, source: .spotify) }
        await executor.waitUntilSuspended()
        await service.clearCache()
        let replacement = await service.image(for: track, source: .spotify)
        XCTAssertNotNil(replacement)
        await executor.resume()
        let oldImage = await first.value
        XCTAssertNil(oldImage)
        let cached = await service.image(for: track, source: .spotify)
        XCTAssertNotNil(cached)
        let count = await executor.count
        XCTAssertEqual(count, 2)
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func makeTrack(
        id: String = "art",
        source: MusicPlayerSource = .spotify
    ) -> Track {
        Track(
            id: id,
            name: "Song",
            artist: "Artist",
            album: "Album",
            duration: 180,
            position: 0,
            isPlaying: true,
            source: source
        )
    }

    private static let onePixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    )!

    private static let twoByTwoPNG: Data = {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        return bitmap.representation(using: .png, properties: [:])!
    }()
}

private actor CountingArtworkExecutor: AppleScriptExecuting {
    private(set) var count = 0
    private let suspendFirst: Bool
    private var continuation: CheckedContinuation<Void, Never>?

    init(suspendFirst: Bool = false) { self.suspendFirst = suspendFirst }

    func run(script: String) async throws -> String {
        count += 1
        if suspendFirst, count == 1 {
            await withCheckedContinuation { continuation = $0 }
        }
        return "https://i.scdn.co/image/art.png"
    }

    func waitUntilSuspended() async {
        while continuation == nil { await Task.yield() }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
