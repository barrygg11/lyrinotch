import SwiftUI
import LyrinotchCore

@MainActor
struct AppearanceSettingsTab: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section(L10n.t("section.appearance_preview")) {
                OverlayAppearancePreview(
                    appearance: model.appearance,
                    usesArtworkColor: model.preferences.lyricColorFromArtwork,
                    artwork: model.appearancePreviewArtwork,
                    artworkAccent: model.appearancePreviewAccent,
                    islandExtraWidth: model.preferences.islandExtraWidth
                )
            }

            Section(L10n.t("section.lyric_appearance")) {
                SettingsSliderRow(
                    L10n.t("layout.font_size", Int(model.appearance.fontSize)),
                    value: fontSizeBinding,
                    in: 12...24,
                    step: 1
                )
                SettingsHelpText(L10n.t("layout.font_size_help"), tone: .tertiary)

                Toggle(
                    L10n.t("toggle.lyric_art_color"),
                    isOn: lyricColorFromArtworkBinding
                )
            }

            Section(L10n.t("section.liquid_glass_targets")) {
                Toggle(L10n.t("toggle.glass_notch"), isOn: liquidGlassOnNotchBinding)
                Toggle(L10n.t("toggle.glass_floating"), isOn: liquidGlassOnFloatingBinding)

                if model.appearance.usesLiquidGlassAnywhere {
                    Picker(L10n.t("picker.style"), selection: glassVariantBinding) {
                        Text(L10n.t("glass.clear")).tag(LiquidGlassVariant.clear)
                        Text(L10n.t("glass.tinted")).tag(LiquidGlassVariant.tinted)
                    }
                    .pickerStyle(.segmented)
                }

                SettingsSliderRow(
                    opacityLabel,
                    value: opacityBinding,
                    in: 0.25...0.95
                )

                SettingsHelpText(L10n.t("help.glass_targets"), tone: .tertiary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var opacityLabel: String {
        let percentage = Int(model.appearance.opacity * 100)
        return model.appearance.usesLiquidGlassAnywhere
            ? L10n.t("opacity.glass", percentage)
            : L10n.t("opacity.classic", percentage)
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { model.appearance.fontSize },
            set: { model.setFontSize($0) }
        )
    }

    private var lyricColorFromArtworkBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.lyricColorFromArtwork },
            set: { model.setLyricColorFromArtwork($0) }
        )
    }

    private var liquidGlassOnNotchBinding: Binding<Bool> {
        Binding(
            get: { model.appearance.liquidGlassOnNotch },
            set: { model.setLiquidGlassOnNotch($0) }
        )
    }

    private var liquidGlassOnFloatingBinding: Binding<Bool> {
        Binding(
            get: { model.appearance.liquidGlassOnFloating },
            set: { model.setLiquidGlassOnFloating($0) }
        )
    }

    private var glassVariantBinding: Binding<LiquidGlassVariant> {
        Binding(
            get: { model.appearance.glassVariant },
            set: { model.setGlassVariant($0) }
        )
    }

    private var opacityBinding: Binding<Double> {
        Binding(
            get: { model.appearance.opacity },
            set: { model.setOpacity($0) }
        )
    }
}
