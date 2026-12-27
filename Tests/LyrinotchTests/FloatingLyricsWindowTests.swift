import AppKit
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class FloatingLyricsWindowTests: XCTestCase {
    private let main = FloatingLyricsDisplay(id: "main", visibleFrame: .init(x: 0, y: 30, width: 1200, height: 750))
    private let secondary = FloatingLyricsDisplay(id: "second", visibleFrame: .init(x: -1000, y: 0, width: 1000, height: 800))
    private let windowSize = CGSize(width: 440, height: 120)

    @MainActor
    func testDesktopWindowAndNotchVisibilityPersistIndependently() {
        let store = PreferencesStore.ephemeral()
        let model = AppModel(store: store, rendersOverlay: false)

        model.setFloatingLyricsWindowVisible(true)
        XCTAssertTrue(store.load().isOverlayVisible)
        XCTAssertTrue(store.load().showsFloatingLyricsWindow)

        model.setOverlayVisible(false)
        XCTAssertFalse(store.load().isOverlayVisible)
        XCTAssertTrue(store.load().showsFloatingLyricsWindow)
    }

    func testResizeKeepsTopLeftFixedAndClampsToVisibleScreen() {
        let screen = CGRect(x: -1000, y: 30, width: 1000, height: 750)
        let initial = CGRect(x: -650, y: 200, width: 440, height: 120)
        let resized = FloatingLyricsWindowLayout.resizedFrame(
            from: initial, delta: CGPoint(x: 300, y: -220),
            minimumSize: CGSize(width: 240, height: 70), visibleFrame: screen
        )
        XCTAssertEqual(resized, CGRect(x: -650, y: 30, width: 650, height: 290))
        let smaller = FloatingLyricsWindowLayout.resizedFrame(
            from: initial, delta: CGPoint(x: -500, y: 120),
            minimumSize: CGSize(width: 240, height: 70), visibleFrame: screen
        )
        XCTAssertEqual(smaller, CGRect(x: -650, y: 250, width: 240, height: 70))
    }

    func testLargerWindowAllowsMoreLyricRowsAtTheSameFontSize() {
        let content = FloatingLyricsContent(
            text: "Sample lyric", translation: "譯文", fontSize: 20,
            reservesTranslationSpace: true, dragHint: "", backgroundOpacity: 0.60
        )
        let original = content.preferredSize(nil)
        let enlarged = content.preferredSize(FloatingLyricsWindowSize(width: 520, height: 240))
        let compact = content.lineCounts(height: original.height)
        let roomy = content.lineCounts(height: enlarged.height)
        XCTAssertEqual(compact.lyric, 2)
        XCTAssertEqual(compact.translation, 2)
        XCTAssertGreaterThan(roomy.lyric, compact.lyric)
        XCTAssertGreaterThan(roomy.translation, compact.translation)
        XCTAssertEqual(content.lyricFontSize, 20)
    }

    func testLockAndStyleChangesKeepDesktopWindowSizeAndLineCapacityStable() {
        let original = FloatingLyricsContent(
            text: "Sample lyric", translation: "譯文", fontSize: 36,
            reservesTranslationSpace: true, dragHint: "", backgroundOpacity: 0.60
        )
        var styled = original
        styled.isLocked = true
        styled.font = .serif
        styled.color = .sky
        XCTAssertNotEqual(styled, original)
        XCTAssertEqual(styled.minimumSize, original.minimumSize)
        XCTAssertEqual(styled.preferredSize(nil), original.preferredSize(nil))
        let rows = styled.lineCounts(height: styled.preferredSize(nil).height)
        XCTAssertEqual(rows.lyric, 2)
        XCTAssertEqual(rows.translation, 2)
        XCTAssertEqual(styled.lyricFontSize, 36)
    }

    @MainActor
    func testLockCancelsDragAndPassesClicksThroughUntilUnlocked() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "Requires an active macOS display")
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = FloatingLyricsWindowController()
        defer { controller.shutdown() }
        controller.onGeometryChange = { _, _ in XCTFail("Cancelling a drag must not persist its geometry") }
        var content = FloatingLyricsContent(
            text: "Sample lyric", translation: nil, fontSize: 24,
            reservesTranslationSpace: false, dragHint: "", backgroundOpacity: 0
        )
        func update() {
            XCTAssertTrue(controller.update(
                savedPosition: nil, savedSize: FloatingLyricsWindowSize(width: 440, height: 120),
                hideInFullscreen: false, content: content
            ))
        }
        update()
        let panel = try XCTUnwrap(NSApp.windows.first {
            $0 is NSPanel && !existing.contains(ObjectIdentifier($0)) && $0.title == L10n.t("floating_lyrics.section")
        })
        let saved = panel.frame
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.hasShadow)
        content.backgroundOpacity = 0.5
        update()
        XCTAssertTrue(panel.hasShadow)
        content.backgroundOpacity = 0
        update()
        XCTAssertFalse(panel.hasShadow)
        let mouseDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: CGPoint(x: 20, y: 20), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        panel.sendEvent(mouseDown)
        panel.setFrameOrigin(CGPoint(x: saved.minX + 12, y: saved.minY))
        update()
        XCTAssertNotEqual(panel.frame, saved, "An ongoing drag should survive normal lyric updates")

        content.isLocked = true
        update()
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.frame, saved)

        content.isLocked = false
        update()
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.frame, saved)
    }

    @MainActor
    func testBackgroundOpacityPersistsIndependentlyOfNotchAppearance() {
        let store = PreferencesStore.ephemeral()
        let model = AppModel(store: store, rendersOverlay: false)
        let original = store.load().appearance.opacity
        model.setFloatingLyricsBackgroundOpacity(0.20)
        XCTAssertEqual(store.load().floatingLyricsBackgroundOpacity, 0.20)
        XCTAssertEqual(store.load().appearance.opacity, original)
    }

    func testSavedPositionStaysOnTheConnectedSecondaryDisplay() {
        let position = FloatingLyricsWindowPosition(x: -900, y: 240)

        XCTAssertEqual(
            FloatingLyricsWindowLayout(size: windowSize, savedPosition: position, displays: [main, secondary])?.frame,
            CGRect(x: -900, y: 240, width: 440, height: 120)
        )
    }

    func testPositionOnDisconnectedDisplayReturnsToMainDisplay() {
        let position = FloatingLyricsWindowPosition(x: -900, y: 240)

        XCTAssertEqual(
            FloatingLyricsWindowLayout(size: windowSize, savedPosition: position, displays: [main])?.frame,
            CGRect(x: 380, y: 102, width: 440, height: 120)
        )
    }

    func testPartiallyOffscreenPositionIsClampedWithoutResizing() {
        let position = FloatingLyricsWindowPosition(x: 1100, y: 750)

        XCTAssertEqual(
            FloatingLyricsWindowLayout(size: windowSize, savedPosition: position, displays: [main])?.frame,
            CGRect(x: 760, y: 660, width: 440, height: 120)
        )
    }

    func testRearrangedAndRescaledDisplayKeepsItsRelativePositionAfterReconnecting() throws {
        let frame = CGRect(x: -860, y: 510, width: 440, height: 120)
        let saved = secondary.position(of: frame)
        XCTAssertEqual(saved.anchor, .init(displayID: "second", relativeX: 0.25, relativeY: 0.75))
        let replacement = FloatingLyricsDisplay(id: "other", visibleFrame: secondary.visibleFrame)
        let disconnected = FloatingLyricsWindowLayout(size: windowSize, savedPosition: saved, displays: [main, replacement])
        XCTAssertEqual(disconnected?.frame, CGRect(x: 380, y: 102, width: 440, height: 120))

        let moved = FloatingLyricsDisplay(id: "second", visibleFrame: .init(x: 1200, y: -50, width: 1440, height: 920))
        let restored = try XCTUnwrap(FloatingLyricsWindowLayout(
            size: windowSize, savedPosition: saved, displays: [main, replacement, moved]
        ))
        XCTAssertEqual(restored.display.id, "second")
        XCTAssertEqual(restored.frame, CGRect(x: 1450, y: 550, width: 440, height: 120))
    }

    func testResizedPanelStoresNewGeometryAndKeepsItsTopRightAnchor() throws {
        let resized = FloatingLyricsWindowLayout.resizedFrame(
            from: CGRect(x: -600, y: 680, width: 440, height: 120), delta: CGPoint(x: 250, y: -90),
            minimumSize: CGSize(width: 240, height: 64), visibleFrame: secondary.visibleFrame
        )
        let saved = secondary.position(of: resized)
        XCTAssertEqual(saved.anchor, .init(displayID: "second", relativeX: 1, relativeY: 1))
        let restored = try XCTUnwrap(FloatingLyricsWindowLayout(
            size: resized.size, savedPosition: saved, displays: [main, secondary]
        ))
        XCTAssertEqual(restored.frame, resized)
        let reset = try XCTUnwrap(FloatingLyricsWindowLayout(
            size: windowSize, savedPosition: saved, displays: [main, secondary]
        ))
        XCTAssertEqual(reset.frame, CGRect(x: -440, y: 680, width: 440, height: 120))
    }

    func testRelativePositionSnapsToBackingPixelsWithoutCrossingEdges() {
        let screen = FloatingLyricsDisplay(id: "retina", visibleFrame: main.visibleFrame, scale: 2)
        let anchor = FloatingLyricsWindowPosition.Anchor(displayID: "retina", relativeX: 0.5007, relativeY: 1.1)
        let size = CGSize(width: 440, height: 120.5)
        let frame = screen.frame(size: size, anchor: anchor)
        XCTAssertEqual(frame.minX, 380.5)
        XCTAssertEqual(frame.maxY, main.visibleFrame.maxY)
        XCTAssertEqual(FloatingLyricsWindowLayout(
            size: size, savedPosition: screen.position(of: frame), displays: [screen]
        )?.frame, frame)
    }
}
