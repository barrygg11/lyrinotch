import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class AppDiagnosticsTests: XCTestCase {
    func testGitHubReportOnlyOpensAnEmptyTemplate() throws {
        var urls: [URL] = []
        let result = AppInfo.openBugReport { url in
            urls.append(url)
            return true
        }
        XCTAssertEqual(result, .openedWeb)
        XCTAssertEqual(urls.count, 1)
        let url = try XCTUnwrap(urls.first)
        XCTAssertEqual(url.host, "github.com")
        XCTAssertTrue(url.path.hasSuffix("/issues/new"))
        try assertEmptyReport(url, titleKey: "title")
    }

    func testMailFallbackAlsoOmitsDiagnosticsAndReportsOpenFailure() throws {
        var urls: [URL] = []
        let result = AppInfo.openBugReport { url in
            urls.append(url)
            return url.scheme == "mailto"
        }
        XCTAssertEqual(result, .openedMail)
        XCTAssertEqual(urls.count, 2)
        let url = try XCTUnwrap(urls.last)
        XCTAssertEqual(url.scheme, "mailto")
        try assertEmptyReport(url, titleKey: "subject")
        XCTAssertEqual(AppInfo.openBugReport(openURL: { _ in false }), .openFailed)
    }

    private func assertEmptyReport(_ url: URL, titleKey: String) throws {
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first { $0.name == titleKey }?.value, "Lyrinotch — bug report")
        let headings = ["bug.what_happened", "bug.steps", "bug.expected"].map { "## " + L10n.t($0) }
        let body = try XCTUnwrap(items.first { $0.name == "body" }?.value)
        XCTAssertEqual(body.components(separatedBy: .newlines).filter { !$0.isEmpty }, headings)
    }

    func testFrameCountersAreExportedWithoutFillingEventBuffer() {
        let diagnostics = AppDiagnostics()
        diagnostics.recordDisplayWakeup()
        diagnostics.recordOverlayPublication()
        diagnostics.recordOverlayPublication()
        XCTAssertEqual(diagnostics.recentEventCount, 0)
        let text = diagnostics.recentText()
        XCTAssertTrue(text.contains("display_timer_fires=1"))
        XCTAssertTrue(text.contains("overlay_publications=2"))
        XCTAssertTrue(text.contains("process_cpu_s="))
    }

    func testRingBufferIsBoundedAndExportsOnlyOperationalFields() {
        let diagnostics = AppDiagnostics(capacity: 3)
        for latency in 1...5 {
            diagnostics.recordPlayback(
                availability: .ready,
                source: .spotify,
                latencyMilliseconds: latency
            )
        }

        let text = diagnostics.recentText(limit: 10)
        XCTAssertEqual(diagnostics.recentEventCount, 3)
        XCTAssertTrue(text.contains("availability=ready"))
        XCTAssertTrue(text.contains("latency_ms=5"))
        XCTAssertFalse(text.contains("latency_ms=1"))
    }

    func testProviderLabelIsSanitizedBeforeExport() {
        let diagnostics = AppDiagnostics(capacity: 2)
        diagnostics.recordLyrics(
            availability: .synced,
            source: "LRCLIB Song Title / Secret",
            lineCount: 10,
            latencyMilliseconds: 20
        )

        let text = diagnostics.recentText()
        XCTAssertTrue(text.contains("provider=unknown"))
        XCTAssertFalse(text.contains("LRCLIB Song Title / Secret"))
        XCTAssertFalse(text.lowercased().contains("secret"))
    }
}
