import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class OverlayInteractionPreferencesTests: XCTestCase {
    func testLegacySettingsUseDwellAndCompactToolbar() throws {
        let preferences = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"isOverlayVisible":false}"#.utf8))
        XCTAssertEqual(preferences.overlayHoverMode, .dwell)
        XCTAssertFalse(preferences.appearance.showTimingControls)
        XCTAssertFalse(preferences.isOverlayVisible)
    }

    @MainActor
    func testInteractionChoicesPersistWhenOtherAppearanceSettingsChange() {
        let store = PreferencesStore.ephemeral()
        let model = AppModel(store: store, rendersOverlay: false)
        model.setOverlayHoverMode(.click)
        model.setShowTimingControls(true)
        model.setFontSize(22)
        let reloaded = store.load()
        XCTAssertEqual(reloaded.overlayHoverMode, .click)
        XCTAssertTrue(reloaded.appearance.showTimingControls)
        XCTAssertEqual(reloaded.appearance.fontSize, 22)
        model.setShowTimingControls(false)
        XCTAssertFalse(store.load().appearance.showTimingControls)
    }
}
