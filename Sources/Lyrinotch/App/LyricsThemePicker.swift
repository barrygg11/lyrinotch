import SwiftUI
import LyrinotchCore

struct ThemeScreenOption: Identifiable, Equatable {
    let id: String
    let name: String
}

/// The display picker changes only the scope being edited, never overlay placement.
@MainActor
struct LyricsThemePicker: View {
    @Binding var selection: LyricsTheme
    @Binding var displayID: String?
    let screens: [ThemeScreenOption]
    @Binding var overrideEnabled: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var inheritsDefault: Bool { displayID != nil && !overrideEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsRow {
                Text(L10n.t("theme.section"))
                    .font(SettingsTheme.section)
                    .accessibilityAddTraits(.isHeader)
            } control: {
                Picker(L10n.t("picker.screen"), selection: $displayID) {
                    Text(L10n.t("theme.default")).tag(String?.none)
                    ForEach(screens) { screen in
                        Text(screen.name).tag(Optional(screen.id))
                    }
                    // Keep a valid selection if a cable is unplugged while editing.
                    if let displayID, !screens.contains(where: { $0.id == displayID }) {
                        Text(L10n.t("screen.missing", displayID)).tag(Optional(displayID))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel(L10n.t("picker.screen"))
                .frame(maxWidth: 350, alignment: .trailing)
            }

            if displayID != nil {
                HStack(spacing: 12) {
                    Toggle(L10n.t("theme.override"), isOn: $overrideEnabled)
                        .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                    if inheritsDefault {
                        SettingsHelpText(L10n.t("theme.inherited"))
                    }
                }
            }

            HStack(spacing: 6) {
                ForEach(LyricsTheme.allCases, id: \.self) { theme in
                    swatch(theme)
                }
            }
            .disabled(inheritsDefault)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.t("theme.section"))
        }
    }

    private func swatch(_ theme: LyricsTheme) -> some View {
        let selected = theme == selection
        let name = L10n.t("theme.\(theme.rawValue)")
        return Button {
            selection = theme
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 16, height: 16)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.background)
                        }
                    }
                    .accessibilityHidden(true)
                Text(name)
                    .font(SettingsTheme.body)
                    .foregroundStyle(theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(theme.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(3)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(SettingsTheme.accent(colorScheme), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
