import AppKit
import Darwin
import Foundation
import ImageIO

/// Loads album artwork for the current track (Spotify URL or Music.app raw data).
public actor ArtworkService {
    private let executor: any AppleScriptExecuting
    nonisolated let session: URLSession
    private let maximumArtworkBytes: Int
    private let maximumArtworkPixels: Int
    private struct CacheEntry {
        var data: Data
        var accessOrdinal: UInt64
    }

    private struct PendingRequest {
        var id: UUID
        var task: Task<Data?, Never>
    }

    private let maximumCacheEntries: Int
    private let maximumCacheBytes: Int
    private var cache: [TrackIdentity: CacheEntry] = [:]
    private var cachedBytes = 0
    private var accessOrdinal: UInt64 = 0
    private var cacheGeneration = UUID()
    private var inFlight: [TrackIdentity: PendingRequest] = [:]

    public init(
        executor: any AppleScriptExecuting = ProcessAppleScriptExecutor(),
        session: URLSession = MediaNetworking.session,
        maximumArtworkBytes: Int = 5_000_000,
        maximumArtworkPixels: Int = 32_000_000,
        maximumCacheEntries: Int = 24,
        maximumCacheBytes: Int = 24_000_000
    ) {
        self.executor = executor
        self.session = session
        self.maximumArtworkBytes = max(1, maximumArtworkBytes)
        self.maximumArtworkPixels = max(1, maximumArtworkPixels)
        self.maximumCacheEntries = max(1, maximumCacheEntries)
        self.maximumCacheBytes = max(0, maximumCacheBytes)
    }

    /// Returns artwork for `track` / `source`, using an in-memory cache per track id.
    @MainActor
    public func image(for track: Track, source: MusicPlayerSource?) async -> NSImage? {
        guard let data = await imageData(for: track, source: source) else { return nil }
        return NSImage(data: data)
    }

    private func imageData(for track: Track, source: MusicPlayerSource?) async -> Data? {
        guard !Task.isCancelled else { return nil }
        guard let resolvedSource = track.source ?? source, !track.name.isEmpty else { return nil }
        let identity = TrackIdentity(track: track, source: resolvedSource)
        if var cached = cache[identity] {
            accessOrdinal &+= 1
            cached.accessOrdinal = accessOrdinal
            cache[identity] = cached
            return cached.data
        }

        let generation = cacheGeneration
        if let pending = inFlight[identity] {
            let data = await pending.task.value
            return generation == cacheGeneration && !Task.isCancelled ? data : nil
        }

        let requestID = UUID()
        let task = Task {
            switch resolvedSource {
            case .spotify: return await self.fetchSpotifyArtwork()
            case .appleMusic: return await self.fetchMusicArtwork()
            }
        }
        inFlight[identity] = PendingRequest(id: requestID, task: task)
        let data = await task.value
        // A cleared cache must not be repopulated by an older download, nor may
        // its completion remove a replacement request for the same track.
        guard generation == cacheGeneration else { return nil }
        if inFlight[identity]?.id == requestID {
            inFlight[identity] = nil
        }
        if let data, !task.isCancelled {
            cache(data, for: identity)
        }
        return Task.isCancelled ? nil : data
    }

    private func cache(_ data: Data, for identity: TrackIdentity) {
        guard data.count <= maximumCacheBytes else { return }
        while cache.count >= maximumCacheEntries || cachedBytes > maximumCacheBytes - data.count {
            guard let oldest = cache.min(by: { $0.value.accessOrdinal < $1.value.accessOrdinal }) else { break }
            cachedBytes -= oldest.value.data.count
            cache.removeValue(forKey: oldest.key)
        }
        accessOrdinal &+= 1
        cache[identity] = CacheEntry(data: data, accessOrdinal: accessOrdinal)
        cachedBytes += data.count
    }

    public func clearCache() {
        cacheGeneration = UUID()
        for request in inFlight.values { request.task.cancel() }
        inFlight.removeAll()
        cache.removeAll()
        cachedBytes = 0
    }

    /// Spotify artwork URLs are restricted to HTTPS on Spotify's image CDNs
    /// so untrusted player metadata or redirects cannot probe arbitrary hosts.
    public static func isTrustedSpotifyArtworkURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(),
              !host.isEmpty,
              !host.hasPrefix("."),
              !host.hasSuffix("."),
              !host.contains("..")
        else { return false }
        let allowedDomains = ["scdn.co", "spotifycdn.com"]
        return allowedDomains.contains { domain in
            host == domain || host.hasSuffix(".\(domain)")
        }
    }

    private func fetchSpotifyArtwork() async -> Data? {
        do {
            let raw = try await executor.run(script: SpotifyAppleScript.artworkURLScript)
            let urlString = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !urlString.isEmpty,
                  let url = URL(string: urlString),
                  Self.isTrustedSpotifyArtworkURL(url)
            else { return nil }
            let loaded = try await BoundedResponseLoader.data(
                for: URLRequest(url: url),
                in: session,
                maximumBytes: maximumArtworkBytes,
                allowRedirect: { Self.isTrustedSpotifyArtworkURL($0) }
            )
            let http = loaded.response
            guard let finalURL = http.url,
                  Self.isTrustedSpotifyArtworkURL(finalURL),
                  (200..<300).contains(http.statusCode),
                  http.mimeType?.lowercased().hasPrefix("image/") == true,
                  http.expectedContentLength <= 0
                    || http.expectedContentLength <= Int64(maximumArtworkBytes)
            else { return nil }
            return validatedImage(from: loaded.data)
        } catch {
            return nil
        }
    }

    private func fetchMusicArtwork() async -> Data? {
        do {
            let raw = try await executor.run(script: MusicAppleScript.artworkFileScript)
            let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return nil }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let temporaryDirectory = FileManager.default.temporaryDirectory
                .standardizedFileURL
                .resolvingSymlinksInPath()
            let resolvedParent = url.deletingLastPathComponent()
                .resolvingSymlinksInPath()
            // Compare canonical paths; URL equality also includes a directory
            // hint that can differ for the TemporaryItems parent.
            let isAllowedTemporaryParent = resolvedParent.path == temporaryDirectory.path
                || (resolvedParent.lastPathComponent == "TemporaryItems"
                    && resolvedParent.deletingLastPathComponent().path == temporaryDirectory.path)
            guard isAllowedTemporaryParent,
                  url.lastPathComponent.hasPrefix("lyrinotch-music-art-"),
                  url.pathExtension == "img"
            else { return nil }
            // Bind the parent and leaf to descriptors. O_NONBLOCK prevents a
            // substituted FIFO from blocking before fstat can reject it.
            // Only directory traversal is needed; TemporaryItems may prohibit
            // listing while permitting access to this known child.
            let parent = open(resolvedParent.path, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
            guard parent >= 0 else { return nil }
            defer { close(parent) }
            let descriptor = openat(parent, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_nlink == 1
            else { return nil }
            defer {
                // Do not remove a different entry substituted during reading.
                var current = stat()
                if fstatat(parent, url.lastPathComponent, &current, AT_SYMLINK_NOFOLLOW) == 0,
                   current.st_dev == info.st_dev, current.st_ino == info.st_ino {
                    _ = unlinkat(parent, url.lastPathComponent, 0)
                }
            }
            guard info.st_size > 0, info.st_size <= maximumArtworkBytes else { return nil }
            let (readLimit, overflow) = maximumArtworkBytes.addingReportingOverflow(1)
            let data = try handle.read(upToCount: overflow ? maximumArtworkBytes : readLimit) ?? Data()
            guard data.count <= maximumArtworkBytes else { return nil }
            return validatedImage(from: data)
        } catch {
            return nil
        }
    }

    /// Inspect encoded dimensions before the main actor constructs NSImage.
    /// This prevents a tiny compressed payload from expanding into an unbounded
    /// bitmap later when artwork colors are sampled.
    private func validatedImage(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0,
              width <= 8_192,
              height <= 8_192,
              width <= maximumArtworkPixels / height
        else { return nil }
        return data
    }
}
