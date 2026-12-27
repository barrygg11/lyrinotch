import AppKit
import ObjectiveC
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class NotchOverlayControllerLayoutTests: XCTestCase {
    @MainActor
    func testReleasingDragOutsideSchedulesCollapseWithoutAnotherMove() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        var pointer = NSPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY - 20)
        var buttons = 0
        let locationMethod = try XCTUnwrap(class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.mouseLocation)))
        let buttonsMethod = try XCTUnwrap(class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.pressedMouseButtons)))
        let locationBlock: @convention(block) () -> NSPoint = { pointer }
        let buttonsBlock: @convention(block) () -> Int = { buttons }
        let locationIMP = imp_implementationWithBlock(locationBlock)
        let buttonsIMP = imp_implementationWithBlock(buttonsBlock)
        let originalLocation = method_setImplementation(locationMethod, locationIMP)
        let originalButtons = method_setImplementation(buttonsMethod, buttonsIMP)
        defer {
            method_setImplementation(locationMethod, originalLocation)
            method_setImplementation(buttonsMethod, originalButtons)
            imp_removeBlock(locationIMP)
            imp_removeBlock(buttonsIMP)
        }
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = NotchOverlayController()
        defer { controller.shutdown() }
        controller.apply(appearance: .default, screenPlacement: .mainDisplay, verticalOffset: 0, hoverMode: .immediate)
        controller.update(track: .empty, lines: [], position: 0, lyricsAvailability: .synced,
                          statusMessage: nil, islandMode: .expanded)
        controller.setVisible(true)
        let panel = try XCTUnwrap(NSApp.windows.first { $0 is NotchPanel && !existing.contains(ObjectIdentifier($0)) })
        panel.orderOut(nil)
        pointer = NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 20)
        var transitions: [Bool] = []
        controller.onHoverChanged = { transitions.append($0) }

        func send(_ type: NSEvent.EventType) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            NSApp.sendEvent(event)
        }
        try send(.mouseMoved)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(transitions, [true], "The real local monitor must receive pointer entry")
        buttons = 1
        pointer = NSPoint(x: screen.frame.minX, y: screen.frame.minY)
        try send(.leftMouseDragged)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(transitions, [true], "Keep controls active during the drag")
        buttons = 0
        try send(.leftMouseUp)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(transitions, [true, false], "Mouse up outside must start the exit grace period")
    }

    @MainActor
    func testTranslationEnabledKeepsPanelFrameStableAsTextChanges() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "Requires an active macOS display")
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = NotchOverlayController()
        defer { controller.shutdown() }
        controller.apply(appearance: OverlayAppearance(fontSize: 24, showAdjacentLines: true),
                         screenPlacement: .mainDisplay, verticalOffset: 0)
        controller.update(track: .empty, lines: [], position: 0, lyricsAvailability: .synced,
                          statusMessage: nil, islandMode: .expanded, reservesTranslationSpace: true)
        controller.setVisible(true)
        let panel = try XCTUnwrap(NSApp.windows.first { $0 is NotchPanel && !existing.contains(ObjectIdentifier($0)) })
        panel.orderOut(nil)
        let initialFrame = panel.frame

        for translation: String? in ["Translated lyric", nil] {
            controller.update(track: .empty, lines: [], position: 1, lyricsAvailability: .synced,
                              statusMessage: nil, islandMode: .expanded, translationText: translation,
                              reservesTranslationSpace: true)
            XCTAssertEqual(panel.frame, initialFrame)
        }
    }

    @MainActor
    func testTranslationArrivalAndRemovalResizePanelKeepingTopEdge() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = NotchOverlayController()
        defer { controller.shutdown() }
        var appearance = OverlayAppearance.default
        appearance.fontSize = 24
        appearance.showAdjacentLines = true
        appearance.showTimingControls = true
        controller.apply(appearance: appearance, screenPlacement: .mainDisplay, verticalOffset: 0)
        controller.update(track: .empty, lines: [], position: 0, lyricsAvailability: .synced,
                          statusMessage: nil, islandMode: .expanded)
        controller.setVisible(true)
        let panel = try XCTUnwrap(NSApp.windows.first { $0 is NotchPanel && !existing.contains(ObjectIdentifier($0)) })
        panel.orderOut(nil)
        let initialFrame = panel.frame

        for translation: String? in ["Translated lyric", "Another translated lyric", "  ", nil] {
            controller.update(track: .empty, lines: [], position: 1, lyricsAvailability: .synced,
                              statusMessage: nil, islandMode: .expanded, translationText: translation)
            let hasTranslation = translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let expected = IslandVisualGeometry.contentSize(
                presentation: controller.presentationStyle, deviceNotch: screen.lyrinotchSize,
                islandExtraWidth: 0, showAdjacentLines: true, hasTranslation: hasTranslation,
                fontSize: 24, showTimingControls: true
            )
            XCTAssertEqual(panel.frame.size, expected)
            XCTAssertEqual(panel.frame.maxY, initialFrame.maxY)
            if hasTranslation { XCTAssertGreaterThan(panel.frame.height, initialFrame.height) }
        }
        XCTAssertEqual(panel.frame, initialFrame)
    }
}
