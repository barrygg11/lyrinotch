import SwiftUI

/// Hallmark Ribbon, two-in-the-morning, adapted to the native overlay.
package enum OverlayPalette {
    package static let camera = Color.black
    static let surface = Color(red: 0.052, green: 0.063, blue: 0.083)
    package static let ink = Color(red: 0.95, green: 0.94, blue: 0.91)
    package static let secondary = Color(red: 0.79, green: 0.80, blue: 0.82)
    package static let muted = Color(red: 0.66, green: 0.68, blue: 0.71)
    static let accent = Color(red: 0.94, green: 0.76, blue: 0.52)
    static let control = ink.opacity(0.10)
    package static let rule = ink.opacity(0.16)
}

struct OverlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.48)
            .background {
                if isEnabled && isHovered {
                    Capsule().fill(OverlayPalette.control)
                }
            }
            .overlay {
                if isFocused {
                    Capsule().strokeBorder(OverlayPalette.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onHover { isHovered = $0 }
    }
}
