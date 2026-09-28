import AppKit
import SwiftUI
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class OverlayAppearancePreviewTests: XCTestCase {
    @MainActor
    func testPreviewPassesAppearanceAndArtworkToAnInertProductionOverlay() {
        let artwork = NSImage(size: CGSize(width: 8, height: 8))
        var appearance = OverlayAppearance.default
        appearance.showTrackTitle = true
        appearance.showAdjacentLines = true
        appearance.fontSize = 24
        appearance.liquidGlassOnFloating = true
        let preview = OverlayAppearancePreview(
            appearance: appearance,
            usesArtworkColor: true,
            artwork: artwork,
            artworkAccent: .orange,
            islandExtraWidth: 120
        )
        let overlay = preview.overlay(presentation: .floatingHUD, mode: .expanded)

        XCTAssertEqual(overlay.appearance, appearance)
        XCTAssertTrue(overlay.artwork === artwork)
        XCTAssertEqual(overlay.lyricAccent, .orange)
        XCTAssertEqual(overlay.islandExtraWidth, 120)
        XCTAssertEqual(overlay.presentationStyle, .floatingHUD)
        XCTAssertFalse(overlay.hasPhysicalNotch)
        XCTAssertEqual(overlay.islandMode, .expanded)
        XCTAssertFalse(overlay.isPresentationActive)
        XCTAssertNil(overlay.onToggleExpand)
        XCTAssertNil(overlay.onPlayPause)
        XCTAssertNil(overlay.onNext)
        XCTAssertNil(overlay.onPrevious)
        XCTAssertNil(overlay.onSeek)
        XCTAssertNil(overlay.onRefreshLyrics)
        XCTAssertNil(overlay.onNudgeTrackOffset)
        XCTAssertNil(overlay.onResetTrackOffset)
        XCTAssertEqual(LyricLine.activeIndex(in: overlay.lines, at: overlay.position), 1)
    }

    @MainActor
    func testArtworkColorRequiresBothPreferenceAndAvailableColor() {
        let cases: [(Bool, Color?)] = [(false, .orange), (true, nil)]
        for (enabled, accent) in cases {
            let preview = OverlayAppearancePreview(
                appearance: .default,
                usesArtworkColor: enabled,
                artwork: nil,
                artworkAccent: accent,
                islandExtraWidth: 0
            )
            XCTAssertNil(preview.overlay(presentation: .notchIsland, mode: .collapsed).lyricAccent)
        }
    }

    func testEveryPreviewFitsNarrowSettingsCanvasAtAllSupportedWidths() {
        for presentation in [OverlayPresentationStyle.notchIsland, .floatingHUD] {
            for mode in IslandMode.allCases {
                for extraWidth in [CGFloat(0), CGFloat(120)] {
                    for adjacent in [false, true] {
                        let layout = OverlayAppearancePreviewLayout(
                            presentation: presentation,
                            mode: mode,
                            islandExtraWidth: extraWidth,
                            showAdjacentLines: adjacent
                        )
                        let available = CGSize(width: 360, height: mode == .expanded ? 220 : 88)
                        let scale = layout.scaleToFit(available)
                        XCTAssertGreaterThan(scale, 0)
                        XCTAssertLessThanOrEqual(scale, 1)
                        XCTAssertLessThanOrEqual(layout.canvasSize.width * scale, available.width + 0.001)
                        XCTAssertLessThanOrEqual(layout.canvasSize.height * scale, available.height + 0.001)
                    }
                }
            }
        }
    }

    func testExpandedNotchCanvasIncludesShellPaddingBeyondBodyGeometry() {
        let layout = OverlayAppearancePreviewLayout(
            presentation: .notchIsland,
            mode: .expanded,
            islandExtraWidth: 120,
            showAdjacentLines: true
        )
        let body = IslandVisualGeometry.visualSize(
            presentation: .notchIsland,
            mode: .expanded,
            deviceNotch: OverlayAppearancePreviewLayout.deviceNotchSize,
            islandExtraWidth: 120,
            showAdjacentLines: true
        )
        XCTAssertGreaterThanOrEqual(layout.canvasSize.width, body.width + 16)
        XCTAssertGreaterThanOrEqual(layout.canvasSize.height, body.height + 16)
    }
}
