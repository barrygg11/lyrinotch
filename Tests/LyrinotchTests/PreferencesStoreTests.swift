import XCTest
@testable import LyrinotchCore

final class PreferencesStoreTests: XCTestCase {
    func testOldTranslationPreferenceDoesNotGrantAccessToLocalLyrics() throws {
        let old = Data(#"{"showTranslation":true}"#.utf8)
        var prefs = try JSONDecoder().decode(AppPreferences.self, from: old)
        XCTAssertTrue(prefs.showTranslation)
        XCTAssertFalse(prefs.allowLocalLyricsTranslation)
        for source in ["lrclib", "NetEase", "lyrics.ovh"] {
            XCTAssertTrue(prefs.allowsTranslation(of: .init(availability: .plain, source: source)))
        }
        let local: [String?] = [LocalLRCImporter.sourceIdentifier, TapSyncProject.outputSource,
                                "apple-music", "unrecognized", nil]
        for source in local {
            XCTAssertFalse(prefs.allowsTranslation(of: .init(availability: .synced, source: source)))
        }
        let store = PreferencesStore.ephemeral()
        prefs.allowLocalLyricsTranslation = true
        store.save(prefs)
        let reopened = store.load()
        for source in local {
            XCTAssertTrue(reopened.allowsTranslation(of: .init(availability: .synced, source: source)))
        }
        prefs.showTranslation = false
        XCTAssertFalse(prefs.allowsTranslation(of: .init(availability: .plain, source: "lrclib")))
    }

    func testRoundTrip() {
        let store = PreferencesStore.ephemeral()
        var prefs = AppPreferences.default
        prefs.isOverlayVisible = false
        prefs.showsFloatingLyricsWindow = true
        prefs.floatingLyricsWindowPosition = FloatingLyricsWindowPosition(
            x: -250, y: 120, anchor: .init(displayID: "external", relativeX: 0.3, relativeY: 0.6)
        )
        prefs.floatingLyricsWindowSize = FloatingLyricsWindowSize(width: 560, height: 165)
        prefs.floatingLyricsBackgroundOpacity = 0.25
        prefs.floatingLyricsShadow = 0.4
        prefs.floatingLyricsLocked = true
        prefs.floatingLyricsFontSize = 32
        prefs.floatingLyricsFont = .rounded
        prefs.floatingLyricsColor = .mint
        prefs.appearance = OverlayAppearance(
            opacity: 0.55,
            fontSize: 20,
            showTrackTitle: true,
            showAdjacentLines: true,
            clickThrough: false,
            liquidGlassOnNotch: true,
            liquidGlassOnFloating: true,
            glassVariant: .clear
        )
        prefs.screenPlacement = .specific(displayID: 42, displayName: "Studio Display")
        prefs.verticalOffset = 12
        prefs.launchAtLogin = true
        prefs.hotKeyEnabled = false
        prefs.preferExpanded = true
        prefs.expandOnTrackChange = false
        prefs.preferredLanguage = .japanese
        prefs.displayTraditionalChinese = false
        prefs.lyricOffsetSeconds = 1.5
        prefs.autoCalibrateLyricOffset = false
        prefs.hideInFullscreen = false
        prefs.lyricColorFromArtwork = false
        prefs.islandExtraWidth = 48
        prefs.lyricsSourcePreference = .netEaseFirst
        prefs.showTranslation = true
        prefs.translationTargetLanguage = "en"
        prefs.playerSelectionPreference = .appleMusic

        store.save(prefs)
        let loaded = store.load()

        XCTAssertEqual(loaded, prefs)
    }

    func testCorruptDataFallsBackToDefault() {
        let suiteName = "lyrinotch.tests.corrupt.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(Data("not-json".utf8), forKey: "prefs")
        let store = PreferencesStore(defaults: defaults, key: "prefs")
        XCTAssertEqual(store.load(), .default)
    }

    func testLegacyPayloadUsesDefaultsForMissingFields() throws {
        let data = Data(#"{"isOverlayVisible":false}"#.utf8)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: data)

        XCTAssertFalse(decoded.isOverlayVisible)
        XCTAssertFalse(decoded.showsFloatingLyricsWindow)
        XCTAssertNil(decoded.floatingLyricsWindowPosition)
        XCTAssertNil(decoded.floatingLyricsWindowSize)
        XCTAssertEqual(decoded.floatingLyricsBackgroundOpacity, 0.60)
        XCTAssertEqual(decoded.floatingLyricsShadow, 0.9)
        XCTAssertFalse(decoded.floatingLyricsLocked)
        XCTAssertEqual(decoded.floatingLyricsFontSize, OverlayAppearance.defaultFontSize)
        XCTAssertEqual(decoded.floatingLyricsFont, .system)
        XCTAssertEqual(decoded.floatingLyricsColor, .original)
        XCTAssertEqual(decoded.appearance, .default)
        XCTAssertEqual(decoded.screenPlacement, .preferNotched)
        XCTAssertEqual(decoded.lyricsSourcePreference, .lrclibOnly)
        XCTAssertEqual(decoded.preferredLanguage, .system)
        XCTAssertFalse(decoded.autoCalibrateLyricOffset)
        XCTAssertEqual(decoded.playerSelectionPreference, .automatic)
    }

    func testLegacyDesktopCoordinatesAndShadowLimits() throws {
        let data = Data(#"{"floatingLyricsWindowPosition":{"x":-720,"y":80},"floatingLyricsShadow":1.8}"#.utf8)
        var decoded = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertEqual(decoded.floatingLyricsWindowPosition, .init(x: -720, y: 80))
        XCTAssertEqual(decoded.floatingLyricsShadow, 1)
        decoded.floatingLyricsShadow = -0.1
        XCTAssertEqual(decoded.floatingLyricsShadow, 0)
        decoded.floatingLyricsShadow = .nan
        XCTAssertEqual(decoded.floatingLyricsShadow, 0.9)
    }

    func testLegacyDesktopFontSizeFollowsOverlayOnlyDuringMigration() throws {
        let small = Data(#"{"appearance":{"fontSize":12}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AppPreferences.self, from: small).floatingLyricsFontSize, 17)

        let legacy = Data(#"{"appearance":{"fontSize":21}}"#.utf8)
        var migrated = try JSONDecoder().decode(AppPreferences.self, from: legacy)
        XCTAssertEqual(migrated.floatingLyricsFontSize, 21)
        migrated.appearance.fontSize = 14
        let store = PreferencesStore.ephemeral()
        store.save(migrated)
        XCTAssertEqual(store.load().floatingLyricsFontSize, 21)
        XCTAssertEqual(store.load().appearance.fontSize, 14)
    }

    func testDesktopAppearanceClampsSizesAndRecoversUnknownStyleChoices() throws {
        let data = Data(#"{"floatingLyricsLocked":true,"floatingLyricsFontSize":99,"floatingLyricsFont":"future","floatingLyricsColor":"new"}"#.utf8)
        var preferences = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertTrue(preferences.floatingLyricsLocked)
        XCTAssertEqual(preferences.floatingLyricsFont, .system)
        XCTAssertEqual(preferences.floatingLyricsColor, .original)
        XCTAssertEqual(preferences.floatingLyricsFontSize, 36)
        preferences.floatingLyricsFontSize = 8
        XCTAssertEqual(preferences.floatingLyricsFontSize, 17)
        preferences.floatingLyricsFontSize = .nan
        XCTAssertEqual(preferences.floatingLyricsFontSize, OverlayAppearance.defaultFontSize)
    }

    func testVerticalOffsetClampedOnInit() {
        let high = AppPreferences(verticalOffset: 999)
        XCTAssertEqual(high.verticalOffset, 40, accuracy: 0.001)
        let low = AppPreferences(verticalOffset: -999)
        XCTAssertEqual(low.verticalOffset, -20, accuracy: 0.001)
    }

    func testLyricOffsetClampedOnInit() {
        let high = AppPreferences(lyricOffsetSeconds: 99)
        XCTAssertEqual(high.lyricOffsetSeconds, 5, accuracy: 0.001)
        let low = AppPreferences(lyricOffsetSeconds: -99)
        XCTAssertEqual(low.lyricOffsetSeconds, -5, accuracy: 0.001)
    }

    func testDisplayTraditionalDefaultTrue() {
        XCTAssertTrue(AppPreferences.default.displayTraditionalChinese)
    }

    func testAutoCalibrationDefaultsOff() {
        XCTAssertFalse(AppPreferences.default.autoCalibrateLyricOffset)
        XCTAssertFalse(AppPreferences().autoCalibrateLyricOffset)
    }

    func testLRCLIBOnlyIsDefaultAndSmartRemainsSelectable() throws {
        XCTAssertEqual(AppPreferences.default.lyricsSourcePreference, .lrclibOnly)
        XCTAssertEqual(
            LyricsSourcePreference.settingsCases,
            [.smartAutomatic, .lrclibOnly, .netEaseFirst, .maximumCoverage]
        )

        let explicitSmart = Data(#"{"lyricsSourcePreference":"smartAutomatic"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: explicitSmart)
        XCTAssertEqual(decoded.lyricsSourcePreference, .smartAutomatic)
    }

    func testScreenPlacementLegacyStringDecode() throws {
        // Older builds stored a bare string raw value.
        let data = Data(#""preferNotched""#.utf8)
        let placement = try JSONDecoder().decode(ScreenPlacement.self, from: data)
        XCTAssertEqual(placement, .preferNotched)

        let mouse = try JSONDecoder().decode(ScreenPlacement.self, from: Data(#""mouseCursor""#.utf8))
        XCTAssertEqual(mouse, .mouseCursor)
    }

    func testScreenPlacementSpecificRoundTrip() throws {
        let original = ScreenPlacement.specific(displayID: 69_720, displayName: "Built-in Retina Display")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ScreenPlacement.self, from: data)
        XCTAssertEqual(decoded, original)
    }
}
