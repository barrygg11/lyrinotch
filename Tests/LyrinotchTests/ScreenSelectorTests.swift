import AppKit
import ObjectiveC
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class ScreenSelectorTests: XCTestCase {
    func testMainPlacementAndLabelsIgnoreKeyboardFocus() throws {
        let primary = TestScreen(name: "Primary", id: 1001)
        let secondary = TestScreen(name: "Secondary", id: 1002)

        for focusedScreen in [primary, secondary] {
            try withScreens([primary, secondary], focusedScreen: focusedScreen) {
                XCTAssertTrue(ScreenSelector.screen(for: .mainDisplay) === primary)
                XCTAssertTrue(primary.lyrinotchPickerLabel(modelName: nil)
                    .hasSuffix(" · \(L10n.t("screen.hint_main"))"))
                XCTAssertFalse(secondary.lyrinotchPickerLabel(modelName: nil)
                    .hasSuffix(" · \(L10n.t("screen.hint_main"))"))
            }
        }
    }

    func testMainPlacementAndLabelsFollowSystemPrimaryChange() throws {
        let first = TestScreen(name: "First", id: 1001)
        let second = TestScreen(name: "Second", id: 1002)

        for screens in [[first, second], [second, first]] {
            try withScreens(screens, focusedScreen: first) {
                XCTAssertTrue(ScreenSelector.screen(for: .mainDisplay) === screens[0])
                XCTAssertTrue(screens[0].lyrinotchPickerLabel(modelName: nil)
                    .hasSuffix(" · \(L10n.t("screen.hint_main"))"))
                XCTAssertFalse(screens[1].lyrinotchPickerLabel(modelName: nil)
                    .hasSuffix(" · \(L10n.t("screen.hint_main"))"))
            }
        }
    }

    func testMissingDisplayFallsBackToSystemPrimaryButSpecificSelectionIsPreserved() throws {
        let primary = TestScreen(name: "Primary", id: 1001)
        let secondary = TestScreen(name: "Secondary", id: 1002)

        try withScreens([primary, secondary], focusedScreen: secondary) {
            XCTAssertTrue(ScreenSelector.screen(for: .specific(displayID: 9999, displayName: "Missing")) === primary)
            XCTAssertTrue(ScreenSelector.screen(for: .specific(displayID: 1002, displayName: "Old name")) === secondary)
            XCTAssertTrue(ScreenSelector.screen(for: .specific(displayID: 9999, displayName: "Secondary")) === secondary)
        }
    }

    func testNoConnectedDisplaysReturnsNil() throws {
        try withScreens([], focusedScreen: nil) {
            XCTAssertNil(ScreenSelector.screen(for: .mainDisplay))
        }
    }

    // Replace only the OS display inventory/focus boundary so these regressions
    // also run on headless CI and computers with a single physical display.
    private func withScreens(
        _ screens: [NSScreen],
        focusedScreen: NSScreen?,
        body: () -> Void
    ) throws {
        let screensMethod = try XCTUnwrap(class_getClassMethod(NSScreen.self, #selector(getter: NSScreen.screens)))
        let mainMethod = try XCTUnwrap(class_getClassMethod(NSScreen.self, #selector(getter: NSScreen.main)))
        let screensBlock: @convention(block) () -> [NSScreen] = { screens }
        let mainBlock: @convention(block) () -> NSScreen? = { focusedScreen }
        let screensIMP = imp_implementationWithBlock(screensBlock)
        let mainIMP = imp_implementationWithBlock(mainBlock)
        let originalScreens = method_setImplementation(screensMethod, screensIMP)
        let originalMain = method_setImplementation(mainMethod, mainIMP)
        defer {
            method_setImplementation(screensMethod, originalScreens)
            method_setImplementation(mainMethod, originalMain)
            imp_removeBlock(screensIMP)
            imp_removeBlock(mainIMP)
        }
        body()
    }
}

private final class TestScreen: NSScreen {
    private let name: String
    private let displayID: UInt32

    init(name: String, id: UInt32) {
        self.name = name
        self.displayID = id
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var localizedName: String { name }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TestScreen else { return false }
        return displayID == other.displayID
    }
    override var hash: Int { Int(displayID) }
    override var deviceDescription: [NSDeviceDescriptionKey: Any] {
        [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: displayID)]
    }
}
