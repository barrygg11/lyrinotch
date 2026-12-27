import AppKit
import SwiftUI
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class OverlayAppearancePreviewTests: XCTestCase {
    func testDesktopPreviewPreservesExternalDisplayAndFlipsVerticalDrag() throws {
        let display = CGRect(x: -1200, y: 30, width: 1200, height: 800)
        let saved = FloatingLyricsWindowPosition(x: -900, y: 225)
        let layout = try XCTUnwrap(DesktopPreviewLayout(
            canvas: CGSize(width: 600, height: 220), sampleSize: CGSize(width: 400, height: 160),
            windowSize: CGSize(width: 400, height: 120), savedPosition: saved,
            displays: [
                .init(id: "main", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)),
                .init(id: "external", visibleFrame: display)
            ]
        ))
        XCTAssertEqual(layout.screen, display)
        let unchanged = layout.position(movedBy: .zero)
        XCTAssertEqual(unchanged.x, saved.x, accuracy: 0.001)
        XCTAssertEqual(unchanged.y, saved.y, accuracy: 0.001)
        let topLeft = layout.position(movedBy: CGSize(width: -2000, height: -2000))
        let bottomRight = layout.position(movedBy: CGSize(width: 2000, height: 2000))
        XCTAssertEqual(topLeft, .init(x: -1200, y: 710, anchor: .init(displayID: "external", relativeX: 0, relativeY: 1)))
        XCTAssertEqual(bottomRight, .init(x: -400, y: 30, anchor: .init(displayID: "external", relativeX: 1, relativeY: 0)))

        let relocated = try XCTUnwrap(DesktopPreviewLayout(
            canvas: CGSize(width: 600, height: 220), sampleSize: CGSize(width: 400, height: 160),
            windowSize: CGSize(width: 400, height: 120), savedPosition: topLeft,
            displays: [
                .init(id: "main", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)),
                .init(id: "external", visibleFrame: CGRect(x: 1440, y: 0, width: 1200, height: 800))
            ]
        ))
        XCTAssertEqual(relocated.origin(movedBy: .zero), .zero)
        XCTAssertEqual(relocated.position(movedBy: .zero), .init(x: 1440, y: 680, anchor: topLeft.anchor))
    }

    func testDesktopPreviewHandlesMissingOrUndersizedDisplays() throws {
        let size = CGSize(width: 600, height: 220)
        XCTAssertNil(DesktopPreviewLayout(
            canvas: size, sampleSize: size, windowSize: size, savedPosition: nil, displays: []
        ))
        let layout = try XCTUnwrap(DesktopPreviewLayout(
            canvas: .zero, sampleSize: size, windowSize: size, savedPosition: nil,
            displays: [.init(id: "small", visibleFrame: CGRect(x: 20, y: 40, width: 320, height: 180))]
        ))
        XCTAssertEqual(layout.position(movedBy: size), .init(
            x: 20, y: 40, anchor: .init(displayID: "small", relativeX: 0.5, relativeY: 0.5)
        ))
    }

    @MainActor
    func testDesktopPreviewUsesStoredStyleAndLockWithoutEnablingTranslation() {
        let store = PreferencesStore.ephemeral()
        let model = AppModel(store: store, rendersOverlay: false)
        model.setFloatingLyricsWindowPosition(.init(x: 100, y: 80))
        model.setFloatingLyricsLocked(true)
        model.setFloatingLyricsWindowPosition(.init(x: 130, y: 160))
        model.setFloatingLyricsFontSize(32)
        model.setFloatingLyricsFont(.serif)
        model.setFloatingLyricsColor(.mint)
        model.setFloatingLyricsShadow(0.35)
        model.setFloatingLyricsShadow(.nan)
        model.setFloatingLyricsBackgroundOpacity(0)
        model.setFontSize(16)

        let stored = store.load()
        let preview = FloatingLyricsContent(
            text: "Sample", translation: "範例", preferences: stored, previewTranslation: true
        )
        XCTAssertTrue(preview.reservesTranslationSpace)
        XCTAssertFalse(stored.showTranslation)
        XCTAssertEqual(preview.lyricFontSize, 32)
        XCTAssertEqual(preview.font, .serif)
        XCTAssertEqual(preview.color, .mint)
        XCTAssertEqual(preview.shadow, 0.35)
        XCTAssertFalse(preview.hasBackground)
        XCTAssertEqual(stored.appearance.fontSize, 16)
        XCTAssertTrue(preview.isLocked)
        XCTAssertEqual(stored.floatingLyricsWindowPosition, .init(x: 100, y: 80))
        model.setFloatingLyricsLocked(false)
        model.setFloatingLyricsWindowPosition(.init(x: 130, y: 160))
        XCTAssertEqual(store.load().floatingLyricsWindowPosition, .init(x: 130, y: 160))
    }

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
