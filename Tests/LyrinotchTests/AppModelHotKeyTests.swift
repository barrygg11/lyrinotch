import XCTest
import LyrinotchCore
@testable import Lyrinotch

final class AppModelHotKeyTests: XCTestCase {
    @MainActor
    func testFirstPointerEntryAfterHotKeyCollapseExpandsIsland() {
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        defer { model.stop() }
        model.setIslandPointerInside(false)
        model.toggleExpand()
        XCTAssertEqual(model.effectiveIslandMode, .expanded)
        model.toggleExpand()
        XCTAssertEqual(model.effectiveIslandMode, .collapsed)
        model.setIslandPointerInside(true)
        XCTAssertEqual(model.effectiveIslandMode, .expanded)
    }

    @MainActor
    func testCustomizedAndDisabledShortcutsPersistAndResetIndividually() {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(hotKeyEnabled: false))
        let model = AppModel(store: store, rendersOverlay: false)
        let custom = HotKeyShortcut(keyCode: 40, modifiers: [.control, .option], displayName: "K")
        XCTAssertNil(model.setHotKeyShortcut(custom, for: .toggleVisibility))
        XCTAssertNil(model.setHotKeyShortcut(nil, for: .toggleExpand))
        XCTAssertEqual(store.load().hotKeyBindings[.toggleVisibility], custom)
        XCTAssertNil(store.load().hotKeyBindings[.toggleExpand])
        XCTAssertNil(model.resetHotKeyShortcut(for: .toggleVisibility))
        XCTAssertEqual(store.load().hotKeyBindings[.toggleVisibility]?.keyCode, 37)
        XCTAssertNil(store.load().hotKeyBindings[.toggleExpand])
    }

    @MainActor
    func testDuplicateOrInvalidChangeKeepsExistingShortcutAndSavedData() {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(hotKeyEnabled: false))
        let model = AppModel(store: store, rendersOverlay: false)
        XCTAssertEqual(model.setHotKeyShortcut(GlobalHotKeyAction.toggleExpand.defaultShortcut, for: .toggleVisibility), .duplicate(.toggleExpand))
        XCTAssertEqual(model.setHotKeyShortcut(HotKeyShortcut(keyCode: 40, modifiers: [], displayName: "K"), for: .toggleVisibility), .modifierRequired)
        XCTAssertEqual(store.load().hotKeyBindings[.toggleVisibility]?.keyCode, 37)
        XCTAssertEqual(model.preferences.hotKeyBindings[.toggleVisibility]?.keyCode, 37)
    }

    @MainActor
    func testResetReportsConflictWithoutChangingEitherBinding() {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(hotKeyEnabled: false))
        let model = AppModel(store: store, rendersOverlay: false)
        XCTAssertNil(model.setHotKeyShortcut(nil, for: .toggleVisibility))
        XCTAssertNil(model.setHotKeyShortcut(GlobalHotKeyAction.toggleVisibility.defaultShortcut, for: .toggleExpand))
        XCTAssertEqual(model.resetHotKeyShortcut(for: .toggleVisibility), .duplicate(.toggleExpand))
        XCTAssertNil(store.load().hotKeyBindings[.toggleVisibility])
        XCTAssertEqual(store.load().hotKeyBindings[.toggleExpand]?.keyCode, 37)
    }
}
