import XCTest
@testable import LyrinotchCore

final class HotKeyBindingsTests: XCTestCase {
    func testRejectsUnmodifiedShiftOnlyAndReservedSystemCombinations() {
        for shortcut in [
            HotKeyShortcut(keyCode: 40, modifiers: [], displayName: "K"),
            HotKeyShortcut(keyCode: 40, modifiers: [.shift], displayName: "K"),
            HotKeyShortcut(keyCode: 12, modifiers: [.command], displayName: "Q"),
            HotKeyShortcut(keyCode: 49, modifiers: [.command], displayName: "Space"),
            HotKeyShortcut(keyCode: 53, modifiers: [.command, .option], displayName: "Escape")
        ] {
            XCTAssertNotNil(HotKeyBindings.default.validationError(for: shortcut, action: .toggleVisibility))
        }
    }

    func testDuplicateDetectionUsesPhysicalKeyAndModifiersNotDisplayName() {
        var bindings = HotKeyBindings.default
        let duplicate = HotKeyShortcut(keyCode: 14, modifiers: [.command, .shift], displayName: "Different layout label")
        XCTAssertEqual(bindings.validationError(for: duplicate, action: .toggleVisibility), .duplicate(.toggleExpand))
        bindings[.toggleExpand] = nil
        XCTAssertNil(bindings.validationError(for: duplicate, action: .toggleVisibility))
    }

    func testSameActionCanKeepItsShortcutAndCustomSafeCombinationIsAccepted() {
        let bindings = HotKeyBindings.default
        XCTAssertNil(bindings.validationError(for: GlobalHotKeyAction.toggleVisibility.defaultShortcut, action: .toggleVisibility))
        XCTAssertNil(bindings.validationError(for: HotKeyShortcut(keyCode: 40, modifiers: [.control, .option], displayName: "K"), action: .toggleVisibility))
    }

    func testMalformedModifiersAndNonKeyCodesCannotRegister() {
        XCTAssertNotNil(HotKeyBindings.default.validationError(for: HotKeyShortcut(keyCode: 40, modifiers: .init(rawValue: 255), displayName: "K"), action: .toggleVisibility))
        XCTAssertNotNil(HotKeyBindings.default.validationError(for: HotKeyShortcut(keyCode: 500, modifiers: [.command, .shift], displayName: "Invalid"), action: .toggleVisibility))
    }
}
