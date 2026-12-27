import Foundation

/// Shared by lyric, translation and artwork requests only. Reuse connections
/// while leaving caching to the services' bounded in-memory stores.
@usableFromInline
enum MediaNetworking {
    @usableFromInline
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()
}
