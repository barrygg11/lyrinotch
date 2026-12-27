import Foundation

#if canImport(SwiftUI)
import SwiftUI

// Hallmark 2.0 · Ribbon · native menu redesign
// The current track leads, with lyrics actions before display controls.

/// Compact menu-bar dropdown for everyday controls.
/// Full configuration lives in the separate Settings window.
public struct MenuBarExtraView: View {
    @Environment(\.colorScheme) private var colorScheme
    public var trackTitle: String
    public var playbackGlyph: String
    public var lyricsLabel: String
    public var islandModeLabel: String
    public var isOverlayVisible: Bool
    public var isIslandExpanded: Bool
    public var lastError: String?
    public var playerStatus: String?
    public var onOpenPlayerSettings: (() -> Void)?
    public var showsFloatingLyricsWindow: Bool
    public var onToggleFloatingLyricsWindow: (() -> Void)?
    public var floatingLyricsLocked: Bool
    public var onToggleFloatingLyricsLock: (() -> Void)?

    public var onToggleOverlay: () -> Void
    public var onToggleExpand: () -> Void
    public var onRefresh: () -> Void
    public var onSearchLyrics: () -> Void
    public var onOpenSettings: () -> Void
    public var onOpenAbout: () -> Void
    public var onOpenDonate: () -> Void
    public var onReportBug: () -> Void
    public var onQuit: () -> Void

    public init(
        trackTitle: String,
        playbackGlyph: String,
        lyricsLabel: String,
        islandModeLabel: String,
        isOverlayVisible: Bool,
        isIslandExpanded: Bool,
        lastError: String?,
        onToggleOverlay: @escaping () -> Void,
        onToggleExpand: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onSearchLyrics: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void,
        onOpenAbout: @escaping () -> Void = {},
        onOpenDonate: @escaping () -> Void = {},
        onReportBug: @escaping () -> Void = {},
        onQuit: @escaping () -> Void,
        playerStatus: String? = nil,
        onOpenPlayerSettings: (() -> Void)? = nil,
        showsFloatingLyricsWindow: Bool = false,
        onToggleFloatingLyricsWindow: (() -> Void)? = nil,
        floatingLyricsLocked: Bool = false,
        onToggleFloatingLyricsLock: (() -> Void)? = nil
    ) {
        self.trackTitle = trackTitle
        self.playbackGlyph = playbackGlyph
        self.lyricsLabel = lyricsLabel
        self.islandModeLabel = islandModeLabel
        self.isOverlayVisible = isOverlayVisible
        self.isIslandExpanded = isIslandExpanded
        self.lastError = lastError
        self.onToggleOverlay = onToggleOverlay
        self.onToggleExpand = onToggleExpand
        self.onRefresh = onRefresh
        self.onSearchLyrics = onSearchLyrics
        self.onOpenSettings = onOpenSettings
        self.onOpenAbout = onOpenAbout
        self.onOpenDonate = onOpenDonate
        self.onReportBug = onReportBug
        self.onQuit = onQuit
        self.playerStatus = playerStatus
        self.onOpenPlayerSettings = onOpenPlayerSettings
        self.showsFloatingLyricsWindow = showsFloatingLyricsWindow
        self.onToggleFloatingLyricsWindow = onToggleFloatingLyricsWindow
        self.floatingLyricsLocked = floatingLyricsLocked
        self.onToggleFloatingLyricsLock = onToggleFloatingLyricsLock
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            trackSummary
            lyricsActions
            separator
            displayActions
            separator
            footer
        }
        .frame(width: MenuBarLayout.width)
        .background(RibbonPalette.canvas(colorScheme))
        .tint(RibbonPalette.accent(colorScheme))
        .id(L10n.current)
    }

    private var trackSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if playerStatus == nil, !playbackGlyph.isEmpty {
                        Text(playbackGlyph).accessibilityHidden(true)
                    }
                    Text(trackTitle)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .font(MenuBarTypography.title)

                if let playerStatus {
                    Text(playerStatus)
                        .font(MenuBarTypography.status)
                        .foregroundStyle(RibbonPalette.secondary(colorScheme))
                }
            }

            if !lyricsLabel.isEmpty {
                statusLine(lyricsLabel, systemImage: "text.quote", lineLimit: 5)
            }
            if let lastError, !lastError.isEmpty {
                statusLine(lastError, systemImage: "exclamationmark.triangle", lineLimit: 3)
            }
            if let onOpenPlayerSettings {
                menuButton(title: L10n.t("tab.system"), systemImage: "gearshape", action: onOpenPlayerSettings)
                    .background(RibbonPalette.canvas(colorScheme), in: RoundedRectangle(cornerRadius: MenuBarLayout.radius))
            }
        }
        .padding(MenuBarLayout.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RibbonPalette.surface(colorScheme))
    }

    private func statusLine(_ text: String, systemImage: String, lineLimit: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .frame(width: MenuBarLayout.iconWidth)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(MenuBarTypography.detail)
        .foregroundStyle(RibbonPalette.secondary(colorScheme))
    }

    private var lyricsActions: some View {
        HStack(spacing: 8) {
            menuButton(
                title: L10n.t("menu.search_lyrics"),
                systemImage: "magnifyingglass",
                emphasized: true,
                action: onSearchLyrics
            )
            menuButton(title: L10n.t("menu.refresh"), systemImage: "arrow.clockwise", action: onRefresh)
        }
        .padding(.horizontal, MenuBarLayout.inset)
        .padding(.vertical, 8)
    }

    private var displayActions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("menu.display_options"))
                .font(MenuBarTypography.status)
                .foregroundStyle(RibbonPalette.secondary(colorScheme))
                .padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                shortcutButton(
                    title: L10n.t(isOverlayVisible ? "menu.hide_overlay" : "menu.show_overlay"),
                    systemImage: isOverlayVisible ? "eye.slash" : "eye",
                    detail: isOverlayVisible && !islandModeLabel.isEmpty ? islandModeLabel : nil,
                    shortcut: .visibility,
                    action: onToggleOverlay
                )
                if isOverlayVisible {
                    shortcutButton(
                        title: L10n.t(isIslandExpanded ? "menu.collapse_overlay" : "menu.expand_overlay"),
                        systemImage: isIslandExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        shortcut: .expand,
                        action: onToggleExpand
                    )
                }
                if let onToggleFloatingLyricsWindow {
                    menuButton(
                        title: L10n.t(showsFloatingLyricsWindow ? "floating_lyrics.hide" : "floating_lyrics.show"),
                        systemImage: "macwindow",
                        action: onToggleFloatingLyricsWindow
                    )
                }
                if showsFloatingLyricsWindow, let onToggleFloatingLyricsLock {
                    menuButton(
                        title: L10n.t(floatingLyricsLocked ? "floating_lyrics.unlock_menu" : "floating_lyrics.lock_menu"),
                        systemImage: floatingLyricsLocked ? "lock.open" : "lock",
                        action: onToggleFloatingLyricsLock
                    )
                }
            }
        }
        .padding(.horizontal, MenuBarLayout.inset)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            shortcutButton(title: L10n.t("menu.settings"), shortcut: .settings, action: onOpenSettings)
                .fixedSize(horizontal: true, vertical: false)
            moreOptions
            Spacer(minLength: 0)
            shortcutButton(title: L10n.t("menu.quit"), shortcut: .quit, role: .destructive, action: onQuit)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, MenuBarLayout.inset)
        .padding(.vertical, 4)
    }

    private var moreOptions: some View {
        Menu {
            Button(L10n.t("menu.about"), systemImage: "info.circle", action: onOpenAbout)
            Button(L10n.t("menu.support"), systemImage: "heart", action: onOpenDonate)
            Button(L10n.t("menu.report_bug"), systemImage: "ladybug", action: onReportBug)
        } label: {
            Text(L10n.t("menu.more_options"))
                .font(MenuBarTypography.action)
                .frame(minWidth: MenuBarLayout.target, minHeight: MenuBarLayout.target)
        }
        .menuStyle(.borderlessButton)
        .tint(.primary)
        .fixedSize()
    }

    private var separator: some View {
        Rectangle()
            .fill(RibbonPalette.rule)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func shortcutButton(
        title: String,
        systemImage: String? = nil,
        detail: String? = nil,
        shortcut: MenuBarShortcut,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        menuButton(title: title, systemImage: systemImage, detail: detail, role: role, hint: shortcut.label, action: action)
            .keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
    }

    private func menuButton(
        title: String,
        systemImage: String?,
        detail: String? = nil,
        role: ButtonRole? = nil,
        hint: String? = nil,
        emphasized: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .frame(width: MenuBarLayout.iconWidth)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(MenuBarTypography.detail)
                            .foregroundStyle(RibbonPalette.secondary(colorScheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let hint {
                    Spacer(minLength: 4)
                    Text(hint)
                        .font(MenuBarTypography.detail)
                        .foregroundStyle(RibbonPalette.secondary(colorScheme))
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
            .font(MenuBarTypography.action)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: MenuBarLayout.target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuBarActionStyle(emphasized: emphasized))
    }
}

private enum MenuBarLayout {
    static let width: CGFloat = 352
    static let inset: CGFloat = 16
    static let target: CGFloat = 44
    static let radius: CGFloat = 8
    static let iconWidth: CGFloat = 16
}

private enum MenuBarTypography {
    static let title = Font.system(size: 19, weight: .semibold)
    static let status = Font.system(size: 12, weight: .medium)
    static let detail = Font.system(size: 12)
    static let action = Font.system(size: 13, weight: .medium)
}

private enum MenuBarShortcut {
    case visibility, expand, settings, quit

    var key: KeyEquivalent {
        switch self {
        case .visibility: "h"
        case .expand: "e"
        case .settings: ","
        case .quit: "q"
        }
    }

    var modifiers: EventModifiers {
        self == .expand ? [.command, .shift] : [.command]
    }

    var label: String {
        let prefix = self == .expand ? "⇧⌘" : "⌘"
        return prefix + String(key.character).uppercased()
    }
}

private struct MenuBarActionStyle: ButtonStyle {
    let emphasized: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let accent = RibbonPalette.accent(colorScheme)
        configuration.label
            .foregroundStyle(emphasized ? accent : Color.primary)
            .opacity(isEnabled ? 1 : 0.5)
            .background {
                let surface = RoundedRectangle(cornerRadius: MenuBarLayout.radius)
                if configuration.isPressed {
                    surface.fill(emphasized ? accent.opacity(0.22) : RibbonPalette.pressed)
                } else if isHovered && isEnabled {
                    surface.fill(emphasized ? accent.opacity(0.16) : RibbonPalette.hover)
                } else if emphasized {
                    surface.fill(accent.opacity(0.10))
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: MenuBarLayout.radius)
                        .strokeBorder(accent, lineWidth: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onHover { isHovered = $0 }
    }
}
#endif
