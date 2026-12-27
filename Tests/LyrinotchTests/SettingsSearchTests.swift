import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class SettingsSearchTests: XCTestCase {
    func testIndexHasUniqueIDsAndLocalizedKeysForEveryTab() {
        let entries = SettingsSearchEntry.all
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertEqual(Set(entries.map(\.target.tab)), Set(SettingsTab.allCases))
        for key in Set(entries.flatMap(\.localizedKeys) + ["settings.search", "settings.search.empty"]) {
            XCTAssertNotNil(L10n.zhHant[key], "Missing Traditional Chinese key: \(key)")
        }
    }

    @MainActor
    func testSearchUsesTheCurrentUILanguageWithoutRestarting() {
        let original = L10n.current
        defer { L10n.current = original }
        let cases: [(AppLanguage, String, String)] = [
            (.traditionalChinese, "快速鍵", "翻譯"),
            (.simplifiedChinese, "快捷键", "翻译"),
            (.english, "keyboard shortcuts", "translation"),
            (.japanese, "ショートカット", "翻訳")
        ]
        for (language, shortcut, translation) in cases {
            L10n.apply(language)
            XCTAssertEqual(SettingsSearchEntry.results(matching: shortcut).first?.target.sectionKey, "section.hotkeys")
            XCTAssertEqual(SettingsSearchEntry.results(matching: translation).first?.target.sectionKey, "section.lyrics_content")
        }
    }

    @MainActor
    func testOpacityOpensTheAppropriatePreview() {
        let original = L10n.current
        defer { L10n.current = original }
        L10n.apply(.traditionalChinese)
        let matches = SettingsSearchEntry.results(matching: "透明度")
        XCTAssertEqual(matches.compactMap(\.target.preview), [.notch, .floating, .desktop])
        XCTAssertTrue(matches.allSatisfy { $0.target.sectionKey == "section.lyric_appearance" })
        let scoped = SettingsSearchEntry.results(matching: "桌面  透明度")
        XCTAssertEqual(scoped.map(\.target), [
            SettingsSearchTarget(tab: .appearance, sectionKey: "section.lyric_appearance", preview: .desktop)
        ])

        L10n.apply(.english)
        XCTAssertEqual(SettingsSearchEntry.results(matching: "  TRANSPARENCY  ").compactMap(\.target.preview),
                       [.notch, .floating, .desktop])
        XCTAssertEqual(SettingsSearchEntry.results(matching: "Liquid Glass").compactMap(\.target.preview),
                       [.notch, .floating])
    }

    @MainActor
    func testExactAliasesLeadToToolsAndPlayerSettings() {
        let original = L10n.current
        defer { L10n.current = original }
        L10n.apply(.traditionalChinese)
        for alias in ["LRC", "ｌｒｃ", " tap  SYNC ", "TapSync"] {
            XCTAssertEqual(SettingsSearchEntry.results(matching: alias).first?.target.sectionKey, "lyrics.advanced_tools")
        }
        for player in ["Spotify", "Apple Music"] {
            let matches = SettingsSearchEntry.results(matching: player)
            XCTAssertEqual(matches.first?.target.sectionKey, "player.preference.section")
            XCTAssertTrue(matches.contains { $0.target.sectionKey == "section.permissions" })
        }
        XCTAssertEqual(SettingsSearchEntry.results(matching: "快取").first?.target.sectionKey, "section.local_data")
        XCTAssertEqual(SettingsSearchEntry.results(matching: " \n ").map(\.id), SettingsSearchEntry.all.map(\.id))
        XCTAssertTrue(SettingsSearchEntry.results(matching: "q9z-nothing-matches").isEmpty)
    }
}
