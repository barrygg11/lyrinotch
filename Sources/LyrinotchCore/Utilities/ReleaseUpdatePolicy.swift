import Foundation

/// Pure update-policy helpers kept in Core so the security boundary is directly testable.
public enum ReleaseUpdatePolicy {
    public static func normalizeVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "v" || value.first == "V" {
            value = String(value.dropFirst())
        }
        if let range = value.range(of: #"^[0-9]+(\.[0-9]+)*"#, options: .regularExpression) {
            return String(value[range])
        }
        return value
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let left = lhs.split(separator: ".").compactMap { Int($0) }
        let right = rhs.split(separator: ".").compactMap { Int($0) }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }

    public static func normalizedSHA256(_ digest: String?) -> String? {
        guard let digest else { return nil }
        let value = digest.lowercased().hasPrefix("sha256:")
            ? String(digest.dropFirst("sha256:".count))
            : digest
        let hex = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
        return hex
    }

    public static func isTrustedGitHubReleaseAssetURL(
        _ url: URL,
        repositoryPath: String
    ) -> Bool {
        guard let parts = releasePathComponents(url, repositoryPath: repositoryPath) else { return false }
        return parts.count >= 6 && parts[3] == "download"
    }

    public static func isTrustedGitHubReleasePageURL(
        _ url: URL,
        repositoryPath: String
    ) -> Bool {
        guard let parts = releasePathComponents(url, repositoryPath: repositoryPath) else { return false }
        return (parts.count == 4 && parts[3] == "latest")
            || (parts.count >= 5 && parts[3] == "tag")
    }

    public static func isTrustedGitHubAPIURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "api.github.com",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443
        else { return false }
        return true
    }

    /// Allows the initial repository release-asset URL plus GitHub's signed
    /// object-storage CDN hosts used for release-asset download redirects.
    public static func isTrustedGitHubAssetDownloadRedirectURL(
        _ url: URL,
        repositoryPath: String
    ) -> Bool {
        if isTrustedGitHubReleaseAssetURL(url, repositoryPath: repositoryPath) {
            return true
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased()
        else { return false }
        switch host {
        case "objects.githubusercontent.com",
             "objects-origin.githubusercontent.com",
             "release-assets.githubusercontent.com",
             "github-releases.githubusercontent.com":
            return true
        default:
            return false
        }
    }

    private static func releasePathComponents(_ url: URL, repositoryPath: String) -> [String]? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "github.com",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443
        else { return nil }
        let encoded = components.percentEncodedPath.lowercased()
        guard !encoded.contains("%2f"), !encoded.contains("%5c") else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let repository = repositoryPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "", repository.count == 2,
              parts.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
              repository.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              parts.count >= 4, parts[1] == repository[0], parts[2] == repository[1],
              parts[3] == "releases"
        else { return nil }
        return Array(parts.dropFirst())
    }
}
