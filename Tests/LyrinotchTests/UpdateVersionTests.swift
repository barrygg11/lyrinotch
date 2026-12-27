import XCTest
@testable import LyrinotchCore

final class UpdateVersionTests: XCTestCase {
    func testNormalizeStripsV() {
        XCTAssertEqual(ReleaseUpdatePolicy.normalizeVersion("v1.2.3"), "1.2.3")
        XCTAssertEqual(ReleaseUpdatePolicy.normalizeVersion("V2.0"), "2.0")
        XCTAssertEqual(ReleaseUpdatePolicy.normalizeVersion("1.0.0-beta"), "1.0.0")
    }

    func testCompare() {
        XCTAssertEqual(ReleaseUpdatePolicy.compareVersions("1.0.0", "1.0.0"), 0)
        XCTAssertTrue(ReleaseUpdatePolicy.compareVersions("1.0.1", "1.0.0") > 0)
        XCTAssertTrue(ReleaseUpdatePolicy.compareVersions("1.0.0", "1.0.1") < 0)
        XCTAssertTrue(ReleaseUpdatePolicy.compareVersions("2.0", "1.9.9") > 0)
        XCTAssertTrue(ReleaseUpdatePolicy.compareVersions("1.0", "1.0.0") == 0)
    }

    func testOnlyTrustsThisRepositoriesHTTPSReleaseAssets() throws {
        let trusted = try XCTUnwrap(URL(
            string: "https://github.com/acme/lyrinotch/releases/download/v1.2/Lyrinotch.dmg"
        ))
        XCTAssertTrue(ReleaseUpdatePolicy.isTrustedGitHubReleaseAssetURL(
            trusted,
            repositoryPath: "acme/lyrinotch"
        ))

        for raw in [
            "http://github.com/acme/lyrinotch/releases/download/v1.2/Lyrinotch.dmg",
            "https://github.com.evil.example/acme/lyrinotch/releases/download/v1.2/Lyrinotch.dmg",
            "https://github.com/acme/other/releases/download/v1.2/Lyrinotch.dmg"
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubReleaseAssetURL(
                url,
                repositoryPath: "acme/lyrinotch"
            ))
        }
    }

    func testNormalizesGitHubDigest() {
        let digest = String(repeating: "aB", count: 32)
        XCTAssertEqual(
            ReleaseUpdatePolicy.normalizedSHA256("sha256:\(digest)"),
            digest.lowercased()
        )
        XCTAssertNil(ReleaseUpdatePolicy.normalizedSHA256("sha256:not-a-digest"))
    }

    func testReleasePagesAreLimitedToThisRepository() throws {
        for raw in [
            "https://github.com/acme/lyrinotch/releases/latest",
            "https://github.com/acme/lyrinotch/releases/tag/v1.2.3",
            "https://github.com:443/acme/lyrinotch/releases/tag/release/v1.2.3"
        ] {
            XCTAssertTrue(ReleaseUpdatePolicy.isTrustedGitHubReleasePageURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
        }
        for raw in [
            "file:///Applications/Calculator.app",
            "http://github.com/acme/lyrinotch/releases/latest",
            "https://github.com.evil.example/acme/lyrinotch/releases/latest",
            "https://github.com/acme/other/releases/latest",
            "https://github.com/acme/lyrinotch/issues/new",
            "https://user@github.com/acme/lyrinotch/releases/latest",
            "https://github.com:8443/acme/lyrinotch/releases/latest",
            "https://github.com/acme/lyrinotch/releases/tag/../../other",
            "https://github.com/acme/lyrinotch/releases/tag/%2e%2e/other"
        ] {
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubReleasePageURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
        }
    }

    func testRejectsAmbiguousAssetPathsAndAuthority() throws {
        for raw in [
            "https://user:pass@github.com/acme/lyrinotch/releases/download/v1/file.dmg",
            "https://github.com:8443/acme/lyrinotch/releases/download/v1/file.dmg",
            "https://github.com/acme/lyrinotch/releases/download/v1/../../other/file.dmg",
            "https://github.com/acme/lyrinotch/releases/download/v1/%2E%2E/file.dmg",
            "https://github.com/acme/lyrinotch/releases/download/v1%2Fother/file.dmg",
            "https://github.com/acme/lyrinotch/releases/download/v1%5Cother/file.dmg"
        ] {
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubAssetDownloadRedirectURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubReleaseAssetURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
        }
    }

    func testTrustedGitHubAPIAndAssetRedirectURLs() throws {
        XCTAssertTrue(ReleaseUpdatePolicy.isTrustedGitHubAPIURL(
            try XCTUnwrap(URL(string: "https://api.github.com/repos/acme/lyrinotch/releases/latest"))
        ))
        for raw in [
            "http://api.github.com/repos/acme/lyrinotch/releases/latest",
            "https://api.github.com.evil.test/repos/acme/lyrinotch/releases/latest",
            "https://user@api.github.com/repos/acme/lyrinotch/releases/latest",
            "https://api.github.com:8443/repos/acme/lyrinotch/releases/latest"
        ] {
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubAPIURL(
                try XCTUnwrap(URL(string: raw))
            ), raw)
        }

        for raw in [
            "https://github.com/acme/lyrinotch/releases/download/v1.2/Lyrinotch.dmg",
            "https://objects.githubusercontent.com/github-production-release-asset-123/file.dmg",
            "https://objects-origin.githubusercontent.com/file.dmg",
            "https://release-assets.githubusercontent.com/github-production-release-asset-123/file.dmg",
            "https://github-releases.githubusercontent.com/123/file.dmg"
        ] {
            XCTAssertTrue(ReleaseUpdatePolicy.isTrustedGitHubAssetDownloadRedirectURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
        }

        for raw in [
            "http://objects.githubusercontent.com/file.dmg",
            "https://raw.githubusercontent.com/acme/lyrinotch/main/Lyrinotch.dmg",
            "https://evil.example/Lyrinotch.dmg",
            "https://github.com/acme/other/releases/download/v1.2/Lyrinotch.dmg",
            "https://user@objects.githubusercontent.com/file.dmg",
            "https://release-assets.githubusercontent.com:8443/file.dmg"
        ] {
            XCTAssertFalse(ReleaseUpdatePolicy.isTrustedGitHubAssetDownloadRedirectURL(
                try XCTUnwrap(URL(string: raw)), repositoryPath: "acme/lyrinotch"
            ), raw)
        }
    }
}
