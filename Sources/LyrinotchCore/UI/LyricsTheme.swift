import SwiftUI

/// Only color roles are themed. The hardware camera cutout stays black.
public enum LyricsTheme: String, CaseIterable, Hashable, Sendable, Codable {
    case classic, dusk, ocean, forest

    public var background: Color {
        switch self {
        case .classic: OverlayPalette.surface
        case .dusk: Color(red: 0.235, green: 0.095, blue: 0.165)
        case .ocean: Color(red: 0.035, green: 0.155, blue: 0.255)
        case .forest: Color(red: 0.050, green: 0.185, blue: 0.145)
        }
    }

    public var foreground: Color {
        switch self {
        case .classic: OverlayPalette.ink
        case .dusk: Color(red: 1, green: 0.93, blue: 0.90)
        case .ocean: Color(red: 0.90, green: 0.96, blue: 1)
        case .forest: Color(red: 0.93, green: 0.99, blue: 0.91)
        }
    }

    public var accent: Color {
        switch self {
        case .classic: OverlayPalette.accent
        case .dusk: Color(red: 1.00, green: 0.62, blue: 0.66)
        case .ocean: Color(red: 0.40, green: 0.85, blue: 1)
        case .forest: Color(red: 0.54, green: 0.94, blue: 0.68)
        }
    }

    package var desktopBackground: Color { self == .classic ? OverlayPalette.camera : background }

    /// A single Text keeps wrapping, ligatures and VoiceOver reading order intact.
    /// nil denotes an untimed line. An empty prefix is the lead-in before the first word.
    package func lyric(_ text: String, highlightedPrefix: String?, ink: Color) -> Text {
        guard let prefix = highlightedPrefix, text.hasPrefix(prefix) else {
            return Text(verbatim: text).foregroundStyle(ink)
        }
        var sung = AttributedString(prefix)
        sung[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = accent
        var upcoming = AttributedString(String(text.dropFirst(prefix.count)))
        upcoming[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = ink.opacity(0.75)
        sung.append(upcoming)
        return Text(sung)
    }
}
