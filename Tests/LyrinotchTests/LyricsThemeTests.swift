import AppKit
import SwiftUI
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class LyricsThemeTests: XCTestCase {
    func testLegacyPreferencesKeepExistingStylesAndIgnoreUnknownThemes() throws {
        let legacy = try JSONDecoder().decode(AppPreferences.self, from: Data(
            #"{"appearance":{"opacity":0.73},"floatingLyricsColor":"mint"}"#.utf8
        ))
        XCTAssertEqual(legacy.appearance.theme, .classic)
        XCTAssertEqual(legacy.appearance.opacity, 0.73)
        XCTAssertEqual(legacy.floatingLyricsColor, .mint)
        XCTAssertTrue(legacy.appearance.highlightsWords)
        XCTAssertTrue(legacy.screenThemes.isEmpty)

        let future = try JSONDecoder().decode(AppPreferences.self, from: Data(
            #"{"appearance":{"theme":"unknown","fontSize":19},"screenThemes":{"1":"dusk","2":"unknown"}}"#.utf8
        ))
        XCTAssertEqual(future.appearance.fontSize, 19)
        XCTAssertEqual(future.theme(for: "1"), .dusk)
        XCTAssertEqual(future.theme(for: "2"), .classic)
        XCTAssertEqual(future.screenThemes.count, 1)
    }

    @MainActor
    func testDisplayOverridePersistsUntilInheritanceRestored() {
        let store = PreferencesStore.ephemeral()
        let model = AppModel(store: store, rendersOverlay: false)
        model.setLyricsTheme(.ocean, for: nil)
        model.setScreenThemeEnabled(true, for: "desk")
        model.setLyricsTheme(.forest, for: nil)
        model.setLyricsTheme(.dusk, for: "studio")
        model.setHighlightsWords(false)
        model.setOpacity(0.45)
        model.setFontSize(16)
        let saved = store.load()
        XCTAssertEqual(saved.theme(for: "desk"), .ocean)
        XCTAssertEqual(saved.theme(for: "studio"), .dusk)
        XCTAssertEqual(saved.theme(for: "new"), .forest)
        XCTAssertFalse(saved.appearance.highlightsWords)
        XCTAssertEqual(saved.screenPlacement, .preferNotched)
        model.setScreenThemeEnabled(false, for: "desk")
        XCTAssertEqual(store.load().theme(for: "desk"), .forest)
        XCTAssertEqual(store.load().screenThemes, ["studio": .dusk])
        model.resetSettings(for: .overlay)
        XCTAssertEqual(store.load().screenThemes, ["studio": .dusk])
        XCTAssertFalse(store.load().appearance.highlightsWords)
        model.resetSettings(for: .appearance)
        XCTAssertTrue(store.load().screenThemes.isEmpty)
        XCTAssertEqual(store.load().appearance, .default)
    }

    @MainActor
    func testScreenIdentityCanResolveIndependentThemes() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Requires a display") }
        let id = screen.lyrinotchThemeID
        XCTAssertFalse(id.isEmpty)
        XCTAssertEqual(screen.lyricsTheme(in: [id: .forest], fallback: .classic), .forest)
        XCTAssertEqual(screen.lyricsTheme(in: ["other": .forest], fallback: .ocean), .ocean)
        XCTAssertEqual(screen.lyricsTheme(in: [:], fallback: .dusk), .dusk)
    }

    func testOriginalInkUsesThemeAndCustomInkKeepsUserChoice() {
        var preferences = AppPreferences(appearance: .init(theme: .forest))
        let themed = FloatingLyricsContent(text: "Line", translation: nil, preferences: preferences)
        XCTAssertEqual(themed.lyricInk, LyricsTheme.forest.foreground)
        preferences.floatingLyricsColor = .warm
        let custom = FloatingLyricsContent(text: "Line", translation: nil, preferences: preferences)
        XCTAssertEqual(custom.lyricInk, FloatingLyricsColor.warm.ink)
    }

    @MainActor
    func testBothNativeWindowsResolveThemeAndPlaybackWordsWithoutRecreatingViews() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Requires a display") }
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(
            isOverlayVisible: false, screenPlacement: .mainDisplay, hideInFullscreen: false,
            screenThemes: [screen.lyrinotchThemeID: .forest]
        ))
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let model = AppModel(store: store, lyricsService: LyricsService(pinnedLyricsStore: .ephemeral()),
                             trackOffsetStore: .ephemeral(), tapSyncStore: .ephemeral())
        defer { model.stop() }
        let track = Track(id: "words", name: "Song", artist: "Artist", album: nil, duration: 90,
                          position: 0, isPlaying: true)
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track, source: .spotify)
        model.lyrics = LyricsSnapshot(availability: .synced, lines: LRCParser.parse("[00:00]A<00:01>B"))
        model.setOverlayVisible(true)
        model.setFloatingLyricsWindowVisible(true)
        let panels = NSApp.windows.filter { !existing.contains(ObjectIdentifier($0)) }
        let desktop = try XCTUnwrap(panels.compactMap { $0.contentView as? NSHostingView<FloatingLyricsView> }.first)
        let overlay = try XCTUnwrap(panels.compactMap { $0.contentView as? NSHostingView<StatefulNotchOverlayView> }.first)
        XCTAssertEqual(desktop.rootView.content.theme, .forest)
        XCTAssertEqual(overlay.rootView.state.content.appearance.theme, .forest)
        XCTAssertEqual(desktop.rootView.content.highlightedPrefix, "A")
        model.setLyricOffsetSeconds(1)
        XCTAssertEqual(desktop.rootView.content.highlightedPrefix, "AB")
        XCTAssertEqual(overlay.rootView.state.content.position, 1, accuracy: 0.001)
        model.setHighlightsWords(false)
        XCTAssertNil(desktop.rootView.content.highlightedPrefix)
        XCTAssertFalse(overlay.rootView.state.content.appearance.highlightsWords)
        model.setScreenThemeEnabled(false, for: screen.lyrinotchThemeID)
        XCTAssertEqual(overlay.rootView.state.content.appearance.theme, .classic)
        XCTAssertEqual(desktop.rootView.content.theme, .classic)
    }

    @MainActor
    func testPreviewHasPartialProgressAndThemeSearchInEveryLocale() {
        let original = L10n.current
        defer { L10n.current = original }
        for language in [AppLanguage.traditionalChinese, .simplifiedChinese, .japanese, .english] {
            L10n.apply(language)
            let sample = WordTimingSample.line
            let prefix = sample.highlightedPrefix(at: WordTimingSample.still)
            XCTAssertFalse(prefix.isEmpty)
            XCTAssertNotEqual(prefix, sample.text)
            XCTAssertEqual(sample.highlightedPrefix(at: WordTimingSample.start), "")
            XCTAssertEqual(sample.highlightedPrefix(at: WordTimingSample.start + 4), sample.text)
            for key in ["theme.words", "theme.ocean", "theme.override"] {
                let hit = SettingsSearchEntry.results(matching: L10n.t(key)).first
                XCTAssertEqual(hit?.target, SettingsSearchTarget(tab: .appearance, sectionKey: "theme.section"))
            }
        }
    }

    @MainActor
    func testWordTimingLabelFollowsCurrentLyrics() {
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        model.lyrics = .init(availability: .synced, lines: LRCParser.parse("[00:00]One <00:02>two"))
        XCTAssertTrue(model.lyrics.hasWordTiming)
        XCTAssertEqual(model.menuLyricsLabel, L10n.t("lyrics.synced_words", 1))
        model.lyrics = .init(availability: .synced, lines: LRCParser.parse("[00:00]One two"))
        XCTAssertFalse(model.lyrics.hasWordTiming)
        XCTAssertEqual(model.menuLyricsLabel, L10n.t("lyrics.synced", 1))
    }
}
