import AppKit
import Darwin
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

/// Opt-in local CPU probe using the real AppModel and overlay, with synthetic
/// playback/lyrics so network, AppleScript and music choice don't skew the run.
final class OverlayPerformanceTests: XCTestCase {
    @MainActor
    func testProfileOverlayFixture() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LYRINOTCH_PROFILE_OVERLAY"] == "1")
        _ = NSApplication.shared
        for trial in 1...2 {
            for scenario in ["collapsed", "expanded", "paused", "hidden"] {
                let start = Date()
                let playing = scenario != "paused"
                let fixture = LyricsSnapshot(
                    availability: .synced,
                    lines: stride(from: 0.0, through: 60.0, by: 5).map {
                        LyricLine(time: $0, text: "Performance fixture \(Int($0))")
                    }
                )
                let model = AppModel(
                    store: .ephemeral(),
                    lyricsSnapshotOverride: { _ in fixture },
                    nowPlayingSnapshotOverride: {
                        NowPlayingSnapshot(
                            availability: .ready,
                            track: Track(
                                id: "performance-fixture", name: "Performance fixture", artist: "Local test",
                                album: nil, duration: 60,
                                position: playing ? Date().timeIntervalSince(start) : 1,
                                isPlaying: playing, positionSampledAt: Date(), source: .spotify
                            ),
                            source: .spotify
                        )
                    },
                    artworkImageOverride: { _, _ in nil },
                    micCalibrationLikelyUsefulOverride: { false }
                )
                model.preferences.hotKeyEnabled = false
                model.preferences.launchAtLogin = false
                model.preferences.expandOnTrackChange = false
                model.preferences.preferExpanded = scenario == "expanded"
                model.preferences.hideInFullscreen = false
                model.preferences.isOverlayVisible = scenario != "hidden"
                model.preferences.showTranslation = false
                model.start()
                // Exclude window creation / first fetch from the steady-state sample.
                try await Task.sleep(for: .seconds(1))
                let cpuStart = cpuSeconds()
                let wallStart = ProcessInfo.processInfo.systemUptime
                try await Task.sleep(for: .seconds(5))
                let elapsed = ProcessInfo.processInfo.systemUptime - wallStart
                let cpu = cpuSeconds() - cpuStart
                model.stop()
                XCTAssertEqual(model.nowPlaying.availability, .ready)
                print(String(
                    format: "OVERLAY_PROFILE trial=%d scenario=%@ elapsed_s=%.3f cpu_s=%.4f average_cpu_percent=%.3f",
                    trial, scenario, elapsed, cpu, 100 * cpu / elapsed
                ))
            }
        }
        print(AppDiagnostics.shared.recentText(limit: 0))
    }

    private func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}
