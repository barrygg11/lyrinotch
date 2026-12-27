import SwiftUI

// Hallmark 2.0 · Ribbon · native settings and menu bar
package enum RibbonPalette {
    package static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.94, green: 0.76, blue: 0.52)
            : Color(red: 0.47, green: 0.29, blue: 0.10)
    }

    package static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.070, green: 0.083, blue: 0.102)
            : Color(red: 0.987, green: 0.979, blue: 0.964)
    }

    package static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.097, green: 0.113, blue: 0.137)
            : Color(red: 0.951, green: 0.937, blue: 0.913)
    }

    package static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.69, green: 0.72, blue: 0.76)
            : Color(red: 0.35, green: 0.32, blue: 0.28)
    }

    package static let rule = Color.primary.opacity(0.15)
    package static let hover = Color.primary.opacity(0.06)
    package static let pressed = Color.primary.opacity(0.10)
}
