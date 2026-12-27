import AppKit
import SwiftUI
import LyrinotchCore

/// Selecting a preview never changes the user's active display or playback.
enum AppearanceTarget: String, CaseIterable, Sendable {
    case notch, floating, desktop

    var titleKey: String { "preview.\(rawValue)" }

    var presentation: OverlayPresentationStyle? {
        switch self {
        case .notch: .notchIsland
        case .floating: .floatingHUD
        case .desktop: nil
        }
    }
}

@MainActor
struct AppearanceSettingsTab: View {
    @Bindable var model: AppModel
    @State private var mode = IslandMode.expanded
    @State private var previewTranslation: Bool?
    @State private var editingDisplayID: String?
    @State private var screens: [ThemeScreenOption] = []
    @State private var playingSample = false
    @State private var samplePosition = WordTimingSample.still
    @Environment(\.colorScheme) private var colorScheme

    private var desktop: Bool { model.appearanceTarget == .desktop }
    private var showsTranslation: Bool { previewTranslation ?? model.preferences.showTranslation }
    private var previewAppearance: OverlayAppearance {
        var value = model.appearance
        value.theme = model.preferences.theme(for: editingDisplayID)
        return value
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                // Pin the preview while the controls below it scroll independently.
                preview(height: max(128, min(220, proxy.size.height * (desktop ? 0.29 : 0.34))))
                    .frame(maxWidth: SettingsTheme.pageWidth)
                    .padding(.horizontal, SettingsTheme.pageInset)
                    .padding(.vertical, 12)
                Divider()
                SettingsScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        themeControls
                            .id("theme.section")
                        appearanceControls
                            .id("section.lyric_appearance")
                        if let presentation = model.appearanceTarget.presentation {
                            glassControls(for: presentation)
                                .id("section.liquid_glass_targets")
                        }
                    }
                    .frame(maxWidth: SettingsTheme.pageWidth, alignment: .leading)
                    .padding(.horizontal, SettingsTheme.pageInset)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                }
                .id(model.appearanceTarget)
            }
            .font(SettingsTheme.body)
        }
        .onAppear { updateScreens() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            updateScreens()
        }
        .onChange(of: model.appearance.highlightsWords) { _, enabled in
            if !enabled { playingSample = false }
        }
        .task(id: playingSample) {
            guard playingSample else {
                samplePosition = WordTimingSample.still
                return
            }
            let line = WordTimingSample.line
            let clock = ContinuousClock()
            let start = clock.now
            samplePosition = WordTimingSample.start
            for word in line.wordTimings {
                do {
                    try await clock.sleep(until: start.advanced(by: .seconds(word.time - WordTimingSample.start)))
                } catch { return }
                samplePosition = word.time
            }
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            playingSample = false
        }
    }

    private func updateScreens() {
        let connected = NSScreen.screens
        screens = connected.enumerated().map { index, screen in
            let name = screen.lyrinotchPickerLabel(modelName: nil)
            let duplicate = connected.filter { $0.localizedName == screen.localizedName }.count > 1
            return ThemeScreenOption(id: screen.lyrinotchThemeID, name: duplicate ? "\(name) · \(index + 1)" : name)
        }
    }

    private var themeControls: some View {
        VStack(spacing: 8) {
            LyricsThemePicker(
                selection: Binding(
                    get: { model.preferences.theme(for: editingDisplayID) },
                    set: { model.setLyricsTheme($0, for: editingDisplayID) }
                ),
                displayID: $editingDisplayID,
                screens: screens,
                overrideEnabled: Binding(
                    get: { editingDisplayID.map { model.preferences.screenThemes[$0] != nil } ?? false },
                    set: { if let id = editingDisplayID { model.setScreenThemeEnabled($0, for: id) } }
                )
            )
            SettingsRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("theme.words"))
                    SettingsHelpText(L10n.t("theme.words_help"))
                }
            } control: {
                HStack(spacing: 14) {
                    Button {
                        playingSample.toggle()
                    } label: {
                        Label(L10n.t(playingSample ? "theme.stop" : "theme.play"),
                              systemImage: playingSample ? "stop.fill" : "play.fill")
                    }
                    .disabled(!model.appearance.highlightsWords)
                    Toggle(L10n.t("theme.words"), isOn: Binding(
                        get: { model.appearance.highlightsWords },
                        set: { model.setHighlightsWords($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help(L10n.t("theme.words_help"))
                }
            }
        }
    }

    private func preview(height: CGFloat) -> some View {
        VStack(spacing: 10) {
            Picker(L10n.t("preview.presentation"), selection: $model.appearanceTarget) {
                ForEach(AppearanceTarget.allCases, id: \.self) { target in
                    Text(L10n.t(target.titleKey)).tag(target)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 490)

            ZStack(alignment: .top) {
                AppearancePreviewBackdrop()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if let presentation = model.appearanceTarget.presentation {
                    OverlayAppearancePreview(
                        appearance: previewAppearance,
                        usesArtworkColor: model.preferences.lyricColorFromArtwork,
                        artwork: model.appearancePreviewArtwork,
                        artworkAccent: model.appearancePreviewAccent,
                        islandExtraWidth: model.preferences.islandExtraWidth,
                        showsTranslation: showsTranslation,
                        presentation: presentation,
                        mode: mode,
                        samplePosition: samplePosition
                    )
                } else {
                    DesktopLyricsPreview(model: model, showsTranslation: showsTranslation,
                                         theme: previewAppearance.theme, samplePosition: samplePosition)
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 12) {
                if desktop {
                    SettingsHelpText(L10n.t(model.preferences.floatingLyricsLocked
                        ? "floating_lyrics.lock_help" : "preview.drag"))
                } else {
                    Picker(L10n.t("preview.mode"), selection: $mode) {
                        ForEach(IslandMode.allCases, id: \.self) { item in
                            Text(item.localizedName).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 235)
                }
                Spacer(minLength: 0)
                if desktop || mode == .expanded {
                    Toggle(L10n.t("preview.translation"), isOn: Binding(
                        get: { showsTranslation },
                        set: { previewTranslation = $0 }
                    ))
                    .toggleStyle(.checkbox)
                    .help(L10n.t("preview.translation_help"))
                    .fixedSize()
                }
            }
            .frame(minHeight: 24)
        }
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t(desktop ? "appearance.desktop_scope" : "appearance.shared_scope"))
                    .font(SettingsTheme.section)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if desktop {
                    Toggle(L10n.t("floating_lyrics.lock"), isOn: Binding(
                        get: { model.preferences.floatingLyricsLocked }, set: { model.setFloatingLyricsLocked($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .help(L10n.t("floating_lyrics.lock_help"))
                }
            }
            AppearanceSlider(
                title: L10n.t("appearance.size"), unit: " pt",
                value: Binding(
                    get: { desktop ? model.preferences.floatingLyricsFontSize : model.appearance.fontSize },
                    set: { if desktop { model.setFloatingLyricsFontSize($0) } else { model.setFontSize($0) } }
                ),
                range: desktop ? AppPreferences.floatingLyricsFontSizeRange : 12...24
            )
            Divider()
            AppearanceSlider(
                title: L10n.t("appearance.opacity"), unit: "%",
                value: Binding(
                    get: { (desktop ? model.preferences.floatingLyricsBackgroundOpacity : model.appearance.opacity) * 100 },
                    set: { if desktop { model.setFloatingLyricsBackgroundOpacity($0 / 100) } else { model.setOpacity($0 / 100) } }
                ),
                range: desktop ? 0...100 : 25...95
            )
            Divider()
            if desktop {
                desktopControls
            } else {
                SettingsToggle(L10n.t("toggle.lyric_art_color"), isOn: Binding(
                    get: { model.preferences.lyricColorFromArtwork }, set: { model.setLyricColorFromArtwork($0) }
                ))
                if model.preferences.lyricColorFromArtwork && model.appearancePreviewAccent == nil {
                    SettingsHelpText(L10n.t("preview.artwork_unavailable"))
                } else {
                    SettingsHelpText(L10n.t(model.appearancePreviewArtwork == nil ? "preview.sample_help" : "preview.artwork_help"))
                }
            }
        }
    }

    @ViewBuilder
    private var desktopControls: some View {
        AppearanceSlider(
            title: L10n.t("floating_lyrics.shadow"), unit: "%",
            value: Binding(
                get: { model.preferences.floatingLyricsShadow * 100 },
                set: { model.setFloatingLyricsShadow($0 / 100) }
            ),
            range: 0...100
        )
        Divider()
        SettingsPicker(L10n.t("appearance.font"), selection: Binding(
            get: { model.preferences.floatingLyricsFont }, set: { model.setFloatingLyricsFont($0) }
        )) {
            ForEach(FloatingLyricsFont.allCases, id: \.self) { font in
                Text(L10n.t("appearance.font.\(font.rawValue)")).tag(font)
            }
        }
        .pickerStyle(.segmented)

        SettingsRow {
            Text(L10n.t("appearance.color"))
        } control: {
            HStack(spacing: 9) {
                ForEach(FloatingLyricsColor.allCases, id: \.self) { color in
                    let selected = model.preferences.floatingLyricsColor == color
                    Button { model.setFloatingLyricsColor(color) } label: {
                        Circle()
                            .fill(color.ink)
                            .overlay(Circle().strokeBorder(SettingsTheme.rule))
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(OverlayPalette.camera)
                                }
                            }
                            .padding(3)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(SettingsTheme.accent(colorScheme), lineWidth: 2)
                                }
                            }
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("appearance.color.\(color.rawValue)"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(L10n.t("appearance.color.\(color.rawValue)"))
                }
            }
        }
        if !model.preferences.showsFloatingLyricsWindow {
            SettingsRow {
                SettingsHelpText(L10n.t("preview.desktop_hidden"))
            } control: {
                Button(L10n.t("floating_lyrics.show")) { model.setFloatingLyricsWindowVisible(true) }
            }
        }
    }

    private func glassControls(for presentation: OverlayPresentationStyle) -> some View {
        SettingsSection(L10n.t("section.liquid_glass_targets")) {
            SettingsToggle(
                L10n.t(presentation == .notchIsland ? "toggle.glass_notch" : "toggle.glass_floating"),
                isOn: Binding(
                    get: { model.appearance.usesLiquidGlass(for: presentation) },
                    set: { enabled in
                        if presentation == .notchIsland {
                            model.setLiquidGlassOnNotch(enabled)
                            if enabled { mode = .expanded }
                        } else {
                            model.setLiquidGlassOnFloating(enabled)
                        }
                    }
                )
            )
            if model.appearance.usesLiquidGlass(for: presentation) {
                SettingsPicker(L10n.t("picker.style"), selection: Binding(
                    get: { model.appearance.glassVariant }, set: { model.setGlassVariant($0) }
                )) {
                    Text(L10n.t("glass.clear")).tag(LiquidGlassVariant.clear)
                    Text(L10n.t("glass.tinted")).tag(LiquidGlassVariant.tinted)
                }
                .pickerStyle(.segmented)
            }
            SettingsHelpText(L10n.t("help.glass_targets"))
        }
    }
}

private struct AppearanceSlider: View {
    let title: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        SettingsRow {
            Text(title).accessibilityHidden(true)
        } control: {
            HStack(spacing: 12) {
                Slider(value: Binding(
                    get: { value },
                    set: { value = $0.rounded() }
                ), in: range) { Text(title) }
                    .labelsHidden()
                    .accessibilityLabel(title)
                    .accessibilityValue(Text("\(Int(value.rounded()))\(unit)"))
                Text("\(Int(value.rounded()))\(unit)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(minWidth: 190, maxWidth: 350)
        }
    }
}
