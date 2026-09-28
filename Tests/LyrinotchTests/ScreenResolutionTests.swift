import AppKit
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class ScreenResolutionTests: XCTestCase {
    func testPlacementModesPreserveLegacyAndFixedIdentity() {
        XCTAssertEqual(ScreenModeSelection(.mainDisplay), .mainDisplay)
        XCTAssertEqual(ScreenModeSelection(.mouseCursor), .mouseCursor)
        XCTAssertEqual(ScreenModeSelection(.specific(displayID: 42, displayName: "Old label")), .fixed)
        XCTAssertEqual(ScreenModeSelection(.preferNotched), .preferNotched)
    }

    func testDisconnectedDisplayReportsPrimaryFallbackAndReconnectRestoresTarget() {
        let primary = ResolutionTestScreen(name: "Primary", id: 1)
        let saved = ResolutionTestScreen(name: "Saved", id: 2)
        let placement = ScreenPlacement.specific(displayID: 2, displayName: "Saved")
        let disconnected = ScreenSelector.resolve(for: placement, screens: [primary], mouseLocation: .zero)
        XCTAssertTrue(disconnected.screen === primary)
        XCTAssertEqual(disconnected.reason, .savedDisplayUnavailable)
        let reconnected = ScreenSelector.resolve(for: placement, screens: [primary, saved], mouseLocation: .zero)
        XCTAssertTrue(reconnected.screen === saved)
        XCTAssertEqual(reconnected.reason, .none)
    }

    func testChangedDisplayIDReportsNameRecovery() {
        let screen = ResolutionTestScreen(name: "Studio", id: 3)
        let result = ScreenSelector.resolve(for: .specific(displayID: 2, displayName: " Studio "), screens: [screen], mouseLocation: .zero)
        XCTAssertTrue(result.screen === screen)
        XCTAssertEqual(result.reason, .savedDisplayNameMatch)
    }

    func testCursorCrossingAndOutsideDisplayFallback() {
        let left = ResolutionTestScreen(name: "Left", id: 1)
        let right = ResolutionTestScreen(name: "Right", id: 2, originX: 100)
        XCTAssertTrue(ScreenSelector.resolve(for: .mouseCursor, screens: [left, right], mouseLocation: CGPoint(x: 150, y: 50)).screen === right)
        let outside = ScreenSelector.resolve(for: .mouseCursor, screens: [left, right], mouseLocation: CGPoint(x: 300, y: 50))
        XCTAssertTrue(outside.screen === left)
        XCTAssertEqual(outside.reason, .cursorOutsideDisplays)
    }

    func testNoDisplaysReportsUnavailableForEveryMode() {
        for placement in [ScreenPlacement.mainDisplay, .mouseCursor, .preferNotched, .specific(displayID: 3, displayName: "Saved")] {
            let result = ScreenSelector.resolve(for: placement, screens: [], mouseLocation: .zero)
            XCTAssertNil(result.screen)
            XCTAssertEqual(result.reason, .noDisplays)
        }
    }
}

private final class ResolutionTestScreen: NSScreen {
    let name: String
    let displayID: UInt32
    let originX: CGFloat
    init(name: String, id: UInt32, originX: CGFloat = 0) {
        self.name = name
        self.displayID = id
        self.originX = originX
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    override var localizedName: String { name }
    override var frame: NSRect { NSRect(x: originX, y: 0, width: 100, height: 100) }
    override var deviceDescription: [NSDeviceDescriptionKey: Any] {
        [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: displayID)]
    }
}
