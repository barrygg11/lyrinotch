import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class SettingsUIRegressionTests: XCTestCase {
    func testFiveSettingsTabsKeepProfessionalLocalizedTitles() {
        XCTAssertEqual(
            SettingsTab.allCases.map(\.titleKey),
            ["tab.general", "tab.display", "tab.lyrics", "tab.appearance", "tab.system"]
        )
        XCTAssertEqual(L10n.en["tab.appearance"], "Appearance")
        XCTAssertEqual(L10n.ja["tab.system"], "プレイヤー")
    }

    func testSpecificPickerIdentityIgnoresLegacyDisplayLabel() {
        XCTAssertEqual(
            ScreenPickerSelection(.specific(displayID: 42, displayName: "Mi Monitor · 主畫面")),
            .specific(displayID: 42)
        )
    }

    func testNotchedPlacementIsAlwaysInTheScreenModePicker() {
        XCTAssertEqual(
            ScreenModeSelection.allCases.map(\.titleKey),
            ["screen.follow_main", "screen.notched", "screen.mouse", "screen.fixed"]
        )
    }

    @MainActor
    func testOpeningDesktopAppearancePreservesWindowVisibilityAndLock() {
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(preferredLanguage: L10n.current, floatingLyricsLocked: true))
        let model = AppModel(store: store, rendersOverlay: false)
        model.selectedSettingsTab = .overlay

        model.openAppearanceSettings(for: .desktop)

        XCTAssertEqual(model.selectedSettingsTab, .appearance)
        XCTAssertEqual(model.appearanceTarget, .desktop)
        XCTAssertFalse(model.preferences.showsFloatingLyricsWindow)
        XCTAssertTrue(model.preferences.floatingLyricsLocked)
    }

    @MainActor
    func testManualTimingRequiresAReadyTrackAndSettledLyrics() {
        let previousLanguage = L10n.current
        defer { L10n.apply(previousLanguage) }
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        let tab = LyricsSettingsTab(model: model)
        model.lyrics = LyricsSnapshot(availability: .synced, lines: [LyricLine(time: 2, text: "Verse")])
        XCTAssertFalse(tab.canAdjustTrackTiming)

        model.nowPlaying = NowPlayingSnapshot(availability: .ready, source: .spotify)
        XCTAssertTrue(tab.canAdjustTrackTiming)
        model.isFetchingLyrics = true
        XCTAssertFalse(tab.canAdjustTrackTiming)
        model.isFetchingLyrics = false
        model.isImportingLocalLRC = true
        XCTAssertFalse(tab.canAdjustTrackTiming)
        model.isImportingLocalLRC = false

        model.lyrics = LyricsSnapshot(availability: .plain, plainLines: ["Verse", "Chorus"])
        XCTAssertTrue(tab.canAdjustTrackTiming, "Estimated plain lyrics can be nudged without a known duration.")
        model.nowPlaying.track.duration = 180
        XCTAssertTrue(tab.canAdjustTrackTiming)
    }

    @MainActor
    func testManualTimingHidesForMissingEmptyOrInvalidTimelines() {
        let previousLanguage = L10n.current
        defer { L10n.apply(previousLanguage) }
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        let tab = LyricsSettingsTab(model: model)
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, source: .appleMusic)
        for status in [LyricsAvailability.notFound, .skipped, .instrumental, .error, .synced, .plain] {
            model.lyrics = LyricsSnapshot(availability: status)
            XCTAssertFalse(tab.canAdjustTrackTiming, status.rawValue)
        }
        model.lyrics = LyricsSnapshot(availability: .plain, plainLines: [" ", "\n"])
        XCTAssertFalse(tab.canAdjustTrackTiming)
        model.lyrics = LyricsSnapshot(availability: .synced, lines: [LyricLine(time: 0, text: " ")])
        XCTAssertFalse(tab.canAdjustTrackTiming)
        model.lyrics = LyricsSnapshot(availability: .synced, lines: [LyricLine(time: .nan, text: "Verse")])
        XCTAssertFalse(tab.canAdjustTrackTiming)
    }

    @MainActor
    func testMenuBarLyricsStatusFollowsPlaybackAndLoadingState() {
        let previousLanguage = L10n.current
        defer { L10n.apply(previousLanguage) }
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        model.setPreferredLanguage(.traditionalChinese)

        model.nowPlaying = .playerNotRunning
        XCTAssertEqual(model.menuBarLyricsStatus, "")

        model.nowPlaying = NowPlayingSnapshot(availability: .ready, source: .spotify)
        model.isFetchingLyrics = true
        XCTAssertEqual(model.menuBarLyricsStatus, "載入歌詞中…")

        model.isFetchingLyrics = false
        model.lyrics = LyricsSnapshot(availability: .notFound, source: "lrclib")
        XCTAssertEqual(model.menuBarLyricsStatus, "歌詞：找不到\nLRCLIB")
    }

    @MainActor
    func testIdleMenuTrackTitleUsesActiveLanguage() {
        let previousLanguage = L10n.current
        defer { L10n.apply(previousLanguage) }

        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        model.nowPlaying = .playerNotRunning

        model.setPreferredLanguage(.traditionalChinese)
        XCTAssertEqual(model.menuTrackTitle, "目前沒有播放")
        model.setPreferredLanguage(.simplifiedChinese)
        XCTAssertEqual(model.menuTrackTitle, "当前没有播放")
        model.setPreferredLanguage(.english)
        XCTAssertEqual(model.menuTrackTitle, "Nothing playing")
        model.setPreferredLanguage(.japanese)
        XCTAssertEqual(model.menuTrackTitle, "再生中の曲はありません")
    }
}
