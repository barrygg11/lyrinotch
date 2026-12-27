import SwiftUI
import LyrinotchCore

/// Stable tab identifiers keep the selected tab in place when the UI language changes.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case overlay
    case lyrics
    case appearance
    case players

    var id: Self { self }

    var titleKey: String {
        switch self {
        case .general: return "tab.general"
        case .overlay: return "tab.display"
        case .lyrics: return "tab.lyrics"
        case .appearance: return "tab.appearance"
        case .players: return "tab.system"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .overlay: return "macbook"
        case .lyrics: return "text.alignleft"
        case .appearance: return "circle.lefthalf.filled"
        case .players: return "play.circle"
        }
    }
}

/// Full settings window with persistent navigation and one independently scrolling page.
@MainActor
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsSearch = false
    @State private var destination: SettingsSearchTarget?
    @State private var pendingReset: SettingsTab?

    var body: some View {
        VStack(spacing: 0) {
            SettingsNavigation(selection: Binding(
                get: { model.selectedSettingsTab },
                set: { tab in
                    destination = nil
                    model.selectedSettingsTab = tab
                }
            ))

            Group {
                switch model.selectedSettingsTab {
                case .general:
                    GeneralSettingsTab(model: model)
                case .overlay:
                    OverlaySettingsTab(model: model)
                case .lyrics:
                    LyricsSettingsTab(model: model)
                case .appearance:
                    AppearanceSettingsTab(model: model)
                case .players:
                    PlayerSettingsTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.settingsFocus, destination?.tab == model.selectedSettingsTab ? destination : nil)
        }
        .frame(minWidth: 630, idealWidth: 710, maxWidth: 900, minHeight: 480, idealHeight: 660, maxHeight: 900)
        .background(SettingsTheme.canvas(colorScheme))
        .tint(SettingsTheme.accent(colorScheme))
        .pickerStyle(.menu)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    destination = nil
                    showsSearch = true
                } label: {
                    Label(L10n.t("settings.search"), systemImage: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .help(L10n.t("settings.search"))
                .popover(isPresented: $showsSearch) {
                    SettingsSearchView { target in
                        showsSearch = false
                        if let preview = target.preview {
                            model.openAppearanceSettings(for: preview)
                        } else {
                            model.selectedSettingsTab = target.tab
                        }
                        destination = target
                    }
                }
                Button {
                    pendingReset = model.selectedSettingsTab
                } label: {
                    Label(L10n.t("settings.reset"), systemImage: "arrow.counterclockwise")
                }
                .help(L10n.t("settings.reset"))
            }
        }
        .onChange(of: model.appearanceTarget) { _, target in
            if destination?.preview != target { destination = nil }
        }
        .alert(
            L10n.t("settings.reset_title", L10n.t((pendingReset ?? model.selectedSettingsTab).titleKey)),
            isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
            presenting: pendingReset
        ) { tab in
            Button(L10n.t("button.cancel"), role: .cancel) {}
            Button(L10n.t("button.offset_reset"), role: .destructive) {
                model.resetSettings(for: tab)
            }
        } message: { tab in
            Text(L10n.t("settings.reset.\(tab.rawValue)"))
        }
        .id("\(model.preferredLanguage.rawValue)-\(model.preferredLanguage.resolved.rawValue)")
        .environment(\.locale, model.preferredLanguage.resolved.locale)
    }
}

private struct SettingsNavigation: View {
    @Binding var selection: SettingsTab
    @FocusState private var focusedTab: SettingsTab?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        selection = tab
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(SettingsTheme.navigationIcon)
                                .accessibilityHidden(true)
                            Text(L10n.t(tab.titleKey))
                                .font(SettingsTheme.navigation)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsTabButtonStyle(isSelected: selection == tab, isFocused: focusedTab == tab))
                    .focused($focusedTab, equals: tab)
                    .accessibilityAddTraits(selection == tab ? .isSelected : [])
                }
            }
            .frame(maxWidth: SettingsTheme.pageWidth)
            .padding(.horizontal, SettingsTheme.pageInset)
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .background(SettingsTheme.surface(colorScheme))

            Rectangle()
                .fill(SettingsTheme.rule)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
        .onMoveCommand { direction in
            guard let focusedTab,
                  let index = SettingsTab.allCases.firstIndex(of: focusedTab)
            else { return }

            let nextIndex: Int
            switch direction {
            case .left: nextIndex = index - 1
            case .right: nextIndex = index + 1
            default: return
            }
            guard SettingsTab.allCases.indices.contains(nextIndex) else { return }
            let next = SettingsTab.allCases[nextIndex]
            selection = next
            self.focusedTab = next
        }
    }
}

private struct SettingsTabButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let accent = SettingsTheme.accent(colorScheme)
        configuration.label
            .foregroundStyle(isSelected ? accent : SettingsTheme.secondary(colorScheme))
            .background {
                if configuration.isPressed {
                    SettingsTheme.pressed
                } else if isHovered {
                    SettingsTheme.hover
                }
            }
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle()
                        .fill(accent)
                        .frame(width: 30, height: 2)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(accent, lineWidth: 2)
                        .padding(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onHover { isHovered = $0 }
    }
}
