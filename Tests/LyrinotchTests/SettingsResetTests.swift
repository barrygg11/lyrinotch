import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class SettingsResetTests: XCTestCase {
    /// The two pages share OverlayAppearance, but own different fields of it.
    private func preferences(customDisplay: Bool = true, customAppearance: Bool = true) -> AppPreferences {
        var prefs = AppPreferences(preferredLanguage: .japanese, playerSelectionPreference: .spotify)
        if customDisplay {
            prefs.isOverlayVisible = false
            prefs.screenPlacement = .mouseCursor
            prefs.hideInFullscreen = false
            prefs.showsFloatingLyricsWindow = true
            prefs.floatingLyricsWindowPosition = .init(x: 80, y: 160)
            prefs.floatingLyricsWindowSize = .init(width: 512, height: 96)
            prefs.floatingLyricsLocked = true
            prefs.preferExpanded = true
            prefs.expandOnTrackChange = false
            prefs.overlayHoverMode = .click
            prefs.verticalOffset = 10
            prefs.islandExtraWidth = 32
            prefs.appearance.clickThrough = false
            prefs.appearance.showTrackTitle = true
            prefs.appearance.showAdjacentLines = true
            prefs.appearance.showTimingControls = true
        }
        if customAppearance {
            prefs.floatingLyricsFont = .serif
            prefs.floatingLyricsFontSize = 32
            prefs.floatingLyricsColor = .mint
            prefs.floatingLyricsBackgroundOpacity = 0.25
            prefs.floatingLyricsShadow = 0.2
            prefs.lyricColorFromArtwork = false
            prefs.appearance.fontSize = 17
            prefs.appearance.opacity = 0.7
            prefs.appearance.liquidGlassOnNotch = true
            prefs.appearance.liquidGlassOnFloating = true
            prefs.appearance.glassVariant = .clear
        }
        return prefs
    }

    @MainActor
    private func assertDisplayReset(_ tab: SettingsTab, expected: AppPreferences) {
        let original = L10n.current
        defer { L10n.current = original }
        let store = PreferencesStore.ephemeral()
        store.save(preferences())
        let model = AppModel(
            store: store,
            lyricsService: LyricsService(pinnedLyricsStore: .ephemeral()),
            trackOffsetStore: .ephemeral(),
            tapSyncStore: .ephemeral(),
            rendersOverlay: false
        )

        model.resetSettings(for: tab)

        XCTAssertEqual(model.preferences, expected)
        XCTAssertEqual(store.load(), expected)
    }

    @MainActor
    func testAppearanceResetPreservesLockedWindowSizePositionAndInteraction() {
        assertDisplayReset(.appearance, expected: preferences(customAppearance: false))
    }

    @MainActor
    func testOverlayResetClearsPlacementAndLockButPreservesDesktopAndOverlayStyles() {
        assertDisplayReset(.overlay, expected: preferences(customDisplay: false))
    }

    @MainActor
    func testLyricsResetRestoresPreferencesAndKeepsPerTrackData() async throws {
        let original = L10n.current
        defer { L10n.current = original }
        let store = PreferencesStore.ephemeral()
        var prefs = preferences()
        prefs.lyricsSourcePreference = .smartAutomatic
        prefs.displayTraditionalChinese = false
        prefs.lyricOffsetSeconds = 1.5
        prefs.autoCalibrateLyricOffset = true
        prefs.showTranslation = true
        prefs.allowLocalLyricsTranslation = true
        prefs.translationTargetLanguage = "ja"
        store.save(prefs)

        let pins = PinnedLyricsStore.ephemeral()
        let offsets = TrackLyricOffsetStore.ephemeral()
        let drafts = TapSyncProjectStore.ephemeral()
        let track = Track(id: "reset", name: "Track", artist: "Artist", album: nil,
                          duration: 120, position: 0, isPlaying: false, source: .spotify)
        let lyrics = LyricsSnapshot(availability: .plain, plainLines: ["first", "second"], source: "lrclib")
        pins.set(lyrics, for: track)
        offsets.set(.init(offsetSeconds: -0.5, confidence: 1, source: "manual"), for: track)
        let draft = try drafts.prepare(for: track, lyrics: lyrics, updatedAt: Date(timeIntervalSinceReferenceDate: 10))
        let model = AppModel(
            store: store,
            lyricsService: LyricsService(pinnedLyricsStore: pins),
            trackOffsetStore: offsets,
            tapSyncStore: drafts,
            nowPlayingSnapshotOverride: { .playerNotRunning },
            rendersOverlay: false
        )

        model.resetSettings(for: .lyrics)
        await model.waitForManualTimelinePersistence()

        XCTAssertEqual(model.preferences, preferences())
        XCTAssertEqual(store.load(), preferences())
        XCTAssertEqual(pins.snapshot(for: track), lyrics)
        XCTAssertEqual(offsets.offset(for: track)?.offsetSeconds, -0.5)
        XCTAssertEqual(drafts.latest(for: track), draft)
    }

    func testAllTabsHaveLocalizedResetWarnings() {
        for table in [L10n.zhHant, L10n.zhHans, L10n.en, L10n.ja] {
            for tab in SettingsTab.allCases {
                let key = "settings.reset.\(tab.rawValue)"
                XCTAssertFalse(table[key, default: ""].isEmpty, "Missing reset warning for \(key)")
            }
        }
    }
}
