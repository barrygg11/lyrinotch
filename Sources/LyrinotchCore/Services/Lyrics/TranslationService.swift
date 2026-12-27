import Foundation

/// Optional line translation (free MyMemory public endpoint; best-effort).
public actor TranslationService {
    public static let shared = TranslationService()

    private struct CacheEntry {
        var text: String
        var accessOrdinal: UInt64
    }

    private var cache: [String: CacheEntry] = [:]
    private var accessOrdinal: UInt64 = 0
    private var cacheGeneration = UUID()
    private let maximumCacheEntries: Int
    nonisolated let session: URLSession
    private let maximumResponseBytes: Int

    public init(
        session: URLSession = MediaNetworking.session,
        maximumResponseBytes: Int = 128_000,
        maximumCacheEntries: Int = 200
    ) {
        self.session = session
        self.maximumResponseBytes = max(1, maximumResponseBytes)
        self.maximumCacheEntries = max(1, maximumCacheEntries)
    }

    public func clearCache() {
        cacheGeneration = UUID()
        cache.removeAll(keepingCapacity: false)
    }

    /// Translate a short lyric line. Empty / already-target-ish text returns nil.
    public func translate(
        _ text: String,
        to targetLang: String
    ) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 400 else { return nil }
        let target = targetLang.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty,
              target.count <= 16,
              target.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-")
              })
        else { return nil }

        let key = "\(target)|\(trimmed)"
        if var cached = cache[key] {
            accessOrdinal &+= 1
            cached.accessOrdinal = accessOrdinal
            cache[key] = cached
            return cached.text
        }
        let generation = cacheGeneration

        // Check kana and Hangul before the shared Han ideographs.
        let source: String
        if TrackQueryNormalizer.looksJapanese(trimmed) {
            source = "ja"
        } else if TrackQueryNormalizer.containsHangul(trimmed) {
            source = "ko"
        } else if TrackQueryNormalizer.containsCJKIdeograph(trimmed) {
            source = "zh-CN"
        } else {
            source = "en"
        }
        if source == target || (source.hasPrefix("zh") && target.hasPrefix("zh")) {
            return nil
        }

        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "langpair", value: "\(source)|\(target)")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Lyrinotch/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let loaded = try await BoundedResponseLoader.data(
                for: request,
                in: session,
                maximumBytes: maximumResponseBytes
            )
            let data = loaded.data
            let http = loaded.response
            guard
                  http.url?.scheme?.lowercased() == "https",
                  http.url?.host?.lowercased() == "api.mymemory.translated.net",
                  (200..<300).contains(http.statusCode),
                  http.expectedContentLength <= 0
                    || http.expectedContentLength <= Int64(maximumResponseBytes),
                  data.count <= maximumResponseBytes,
                  !Task.isCancelled,
                  generation == cacheGeneration
            else {
                return nil
            }
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let resp = json["responseData"] as? [String: Any],
                let translated = resp["translatedText"] as? String
            else { return nil }

            let out = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !out.isEmpty, out.lowercased() != trimmed.lowercased() else { return nil }
            // MyMemory free tier may return quota messages — ignore those.
            if out.localizedCaseInsensitiveContains("MYMEMORY WARNING") { return nil }
            if cache[key] == nil, cache.count >= maximumCacheEntries,
               let oldest = cache.min(by: { $0.value.accessOrdinal < $1.value.accessOrdinal }) {
                cache.removeValue(forKey: oldest.key)
            }
            accessOrdinal &+= 1
            cache[key] = CacheEntry(text: out, accessOrdinal: accessOrdinal)
            return out
        } catch {
            return nil
        }
    }
}
