import SwiftUI
import LyrinotchCore

/// The section key is also the scroll anchor. Multiple appearance results can
/// point at the same controls while selecting a different preview first.
struct SettingsSearchTarget: Equatable, Sendable {
    let tab: SettingsTab
    let sectionKey: String
    let preview: AppearanceTarget?

    init(tab: SettingsTab, sectionKey: String, preview: AppearanceTarget? = nil) {
        self.tab = tab
        self.sectionKey = sectionKey
        self.preview = preview
    }
}

private enum SettingsFocusKey: EnvironmentKey {
    static let defaultValue: SettingsSearchTarget? = nil
}

extension EnvironmentValues {
    var settingsFocus: SettingsSearchTarget? {
        get { self[SettingsFocusKey.self] }
        set { self[SettingsFocusKey.self] = newValue }
    }
}

struct SettingsSearchEntry: Identifiable, Sendable {
    let target: SettingsSearchTarget
    let id: String
    let localizedKeys: [String]
    private let aliases: [String]

    private init(
        _ tab: SettingsTab, _ section: String,
        title: String? = nil, preview: AppearanceTarget? = nil,
        controls: [String] = [], aliases: [String] = []
    ) {
        target = SettingsSearchTarget(tab: tab, sectionKey: section, preview: preview)
        id = title ?? section
        localizedKeys = [tab.titleKey, section, id] + controls
        self.aliases = aliases
    }

    var title: String {
        if target.sectionKey == "section.lyric_appearance" {
            return "\(L10n.t(id)) · \(L10n.t("settings.search.text_background"))"
        }
        return L10n.t(id)
    }

    private static let textControls = [
        "settings.search.text_background", "settings.search.appearance_terms",
        "appearance.size", "appearance.opacity", "section.appearance_preview", "preview.translation"
    ]
    private static let desktopControls = textControls
        + ["appearance.font", "appearance.color", "floating_lyrics.lock", "floating_lyrics.shadow"]
        + FloatingLyricsFont.allCases.map { "appearance.font.\($0.rawValue)" }
        + FloatingLyricsColor.allCases.map { "appearance.color.\($0.rawValue)" }

    static let all: [Self] = [
        .init(.general, "section.language", title: "picker.language", aliases: AppLanguage.allCases.map(\.nativeDisplayName)),
        .init(.general, "section.login", title: "toggle.launch_at_login", controls: ["login.open_settings", "login.approval"]),
        .init(.general, "section.hotkeys", controls: [
            "hotkey.record", "hotkey.reset", "toggle.hotkeys", "settings.search.shortcut_terms",
            "hotkey.action.desktop", "hotkey.action.desktop_lock"
        ]),
        .init(.general, "section.updates", controls: ["settings.current_version", "update.check", "update.install"]),
        .init(.general, "section.local_data", controls: [
            "data.caches.label", "data.offsets.label", "data.manual.label", "data.all.label", "button.clear"
        ]),
        .init(.overlay, "section.screen", controls: [
            "toggle.show_overlay", "picker.screen_mode", "screen.follow_main", "screen.mouse",
            "screen.fixed", "screen.notched", "toggle.hide_fullscreen"
        ]),
        .init(.overlay, "floating_lyrics.section", controls: [
            "floating_lyrics.show", "floating_lyrics.reset_position", "floating_lyrics.reset_size", "floating_lyrics.lock"
        ]),
        .init(.overlay, "section.behavior", controls: [
            "picker.resting_mode", "mode.auto_collapse", "mode.keep_expanded", "hover.mode.label",
            "hover.mode.immediate", "hover.mode.dwell", "hover.mode.click", "toggle.expand_on_track_change"
        ]),
        .init(.overlay, "section.interaction", title: "toggle.click_through"),
        .init(.overlay, "section.expanded_content", controls: [
            "toggle.show_track_title", "toggle.show_adjacent", "toggle.show_timing_controls"
        ]),
        .init(.overlay, "section.layout", controls: ["layout.vertical_offset", "layout.island_width", "button.reset_layout"]),
        .init(.lyrics, "section.current_lyrics", controls: [
            "timing.track_scope", "search.title", "settings.search.offset_terms"
        ]),
        .init(.lyrics, "section.lyrics_source", controls: [
            "lyrics_source.lrclib", "lyrics_source.netease", "lyrics_source.lyrics_ovh"
        ] + LyricsSourcePreference.settingsCases.map(\.displayNameKey), aliases: ["NetEase"]),
        .init(.lyrics, "section.lyrics_content", controls: [
            "toggle.display_traditional", "toggle.show_translation", "picker.translation_target",
            "toggle.translate_local_lyrics"
        ], aliases: ["MyMemory"]),
        .init(.lyrics, "timing.global_scope", controls: ["settings.search.offset_terms"]),
        .init(.lyrics, "section.lyrics_timing", title: "toggle.auto_calibrate_offset",
              controls: ["settings.search.calibration_terms"]),
        .init(.lyrics, "lyrics.advanced_tools", controls: [
            "button.import_lrc", "button.tap_sync", "button.recalibrate_offset", "button.align_next_line"
        ], aliases: ["LRC", "Tap Sync", "TapSync"]),
        .init(.appearance, "theme.section", controls: [
            "theme.classic", "theme.ocean", "theme.dusk", "theme.forest", "theme.words",
            "theme.override", "theme.words_help", "theme.play"
        ], aliases: ["Enhanced LRC", "Karaoke", "卡拉 OK"]),
        .init(.appearance, "section.lyric_appearance", title: "preview.notch", preview: .notch,
              controls: textControls + ["toggle.lyric_art_color"]),
        .init(.appearance, "section.lyric_appearance", title: "preview.floating", preview: .floating,
              controls: textControls + ["toggle.lyric_art_color"], aliases: ["HUD"]),
        .init(.appearance, "section.lyric_appearance", title: "preview.desktop", preview: .desktop,
              controls: desktopControls),
        .init(.appearance, "section.liquid_glass_targets", title: "toggle.glass_notch", preview: .notch,
              controls: ["preview.notch", "section.glass_style", "glass.tinted", "glass.clear"], aliases: ["Liquid Glass"]),
        .init(.appearance, "section.liquid_glass_targets", title: "toggle.glass_floating", preview: .floating,
              controls: ["preview.floating", "section.glass_style", "glass.tinted", "glass.clear"], aliases: ["Liquid Glass"]),
        .init(.players, "player.status.current", controls: ["playback.playing", "playback.paused"]),
        .init(.players, "player.preference.section", controls: [
            "player.preference.label", "player.preference.automatic", "player.preference.spotify", "player.preference.apple_music"
        ], aliases: ["Spotify", "Apple Music"]),
        .init(.players, "section.permissions", controls: [
            "button.check_permission", "button.request_permission", "permission.denied", "help.permissions"
        ], aliases: ["Spotify", "Apple Music"]),
        .init(.players, "section.maintenance", controls: ["button.check_all_permissions", "button.open_automation_settings"])
    ]

    /// Resolve labels against the current language on each search, including
    /// after a language switch. Rank exact names before partial matches such as
    /// “LRC” in “LRCLIB” or “Tap Sync” in the local-data cleanup description.
    static func results(matching query: String) -> [Self] {
        let locale = L10n.current.resolved.locale
        func fold(_ string: String) -> String {
            string.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
        }
        let terms = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return all }
        let phrase = terms.joined(separator: " ")
        var exact = [Self]()
        var titles = [Self]()
        var partial = [Self]()
        for entry in all {
            let aliases = entry.aliases.map(fold)
            let title = fold(entry.title)
            if aliases.contains(phrase) || title == phrase {
                exact.append(entry)
                continue
            }
            if title.contains(phrase) {
                titles.append(entry)
                continue
            }
            let labels = entry.localizedKeys.map { fold(L10n.t($0)) } + aliases
            if terms.allSatisfy({ term in labels.contains { $0.contains(term) } }) {
                partial.append(entry)
            }
        }
        return exact + titles + partial
    }
}

@MainActor
struct SettingsSearchView: View {
    let onSelect: (SettingsSearchTarget) -> Void
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var isSearching: Bool

    var body: some View {
        let results = SettingsSearchEntry.results(matching: query)
        VStack(spacing: 8) {
            TextField(L10n.t("settings.search"), text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onSubmit {
                    if results.indices.contains(selection) { onSelect(results[selection].target) }
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard !results.isEmpty else { return .ignored }
                    let step = press.key == .downArrow ? 1 : -1
                    selection = min(results.count - 1, max(0, selection + step))
                    return .handled
                }

            if results.isEmpty {
                SettingsHelpText(L10n.t("settings.search.empty"))
                    .padding(.vertical, 16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                                resultRow(entry, selected: selection == index)
                                    .id(index)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(8, results.count)) * 36)
                    .onChange(of: selection) { _, index in proxy.scrollTo(index) }
                    .onChange(of: query) { _, _ in proxy.scrollTo(0, anchor: .top) }
                }
            }
        }
        .padding(12)
        .frame(width: 370)
        .onAppear { isSearching = true }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    private func resultRow(_ entry: SettingsSearchEntry, selected: Bool) -> some View {
        Button {
            onSelect(entry.target)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: entry.target.tab.symbol)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(entry.title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(L10n.t(entry.target.tab.titleKey))
                    .font(SettingsTheme.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Image(systemName: "return")
                    .font(SettingsTheme.detail)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .font(SettingsTheme.body)
            .padding(.horizontal, 8)
            .frame(height: 36)
            .contentShape(Rectangle())
            .background(selected ? SettingsTheme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(entry.title)
    }
}
