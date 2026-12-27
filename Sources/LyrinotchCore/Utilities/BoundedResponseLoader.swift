import Foundation

public enum BoundedResponseError: Error, Equatable, Sendable {
    case invalidHTTPResponse
    case responseTooLarge(maximumBytes: Int)
    case untrustedRedirect
}

/// Streams an HTTP response and stops reading once its decompressed body exceeds
/// the caller's byte budget. Content-Length is an early rejection only; the
/// streamed count remains authoritative for chunked and misleading responses.
public enum BoundedResponseLoader {
    public static func data(
        for request: URLRequest,
        in session: URLSession,
        maximumBytes: Int,
        allowRedirect: (@Sendable (URL) -> Bool)? = nil
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        let maximumBytes = max(1, maximumBytes)
        try Task.checkCancellation()
        let originURL = request.url
        let redirectValidator: @Sendable (URL) -> Bool = allowRedirect ?? { target in
            Self.isSameOriginHTTPSRedirect(from: originURL, to: target)
        }
        let redirectDelegate = RedirectFilterDelegate(allowRedirect: redirectValidator)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: redirectDelegate)
        } catch {
            if redirectDelegate.didRejectRedirect {
                throw BoundedResponseError.untrustedRedirect
            }
            throw error
        }
        if redirectDelegate.didRejectRedirect {
            throw BoundedResponseError.untrustedRedirect
        }
        guard let http = response as? HTTPURLResponse else {
            throw BoundedResponseError.invalidHTTPResponse
        }
        if http.expectedContentLength > Int64(maximumBytes) {
            throw BoundedResponseError.responseTooLarge(maximumBytes: maximumBytes)
        }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(min(maximumBytes, Int(http.expectedContentLength)))
        }
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumBytes else {
                throw BoundedResponseError.responseTooLarge(maximumBytes: maximumBytes)
            }
            data.append(byte)
        }
        return (data, http)
    }

    static func isSameOriginHTTPSRedirect(from origin: URL?, to target: URL) -> Bool {
        guard let origin,
              let originComponents = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              let targetComponents = URLComponents(url: target, resolvingAgainstBaseURL: false),
              targetComponents.scheme?.lowercased() == "https",
              targetComponents.user == nil,
              targetComponents.password == nil,
              let originHost = originComponents.host?.lowercased(), !originHost.isEmpty,
              let targetHost = targetComponents.host?.lowercased(), !targetHost.isEmpty,
              originHost == targetHost,
              (originComponents.port ?? 443) == (targetComponents.port ?? 443)
        else { return false }
        return true
    }
}

private final class RedirectFilterDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowRedirect: @Sendable (URL) -> Bool
    private let lock = NSLock()
    private var rejected = false

    init(allowRedirect: @escaping @Sendable (URL) -> Bool) {
        self.allowRedirect = allowRedirect
    }

    var didRejectRedirect: Bool { lock.withLock { rejected } }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url, allowRedirect(target) else {
            lock.withLock { rejected = true }
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
