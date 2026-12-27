#if canImport(SwiftUI)
import SwiftUI

/// Opaque Ribbon surface or Liquid Glass with a readability scrim.
struct SurfaceChrome<S: Shape>: ViewModifier {
    var shape: S
    var appearance: OverlayAppearance
    var useLiquidGlass: Bool
    var solidTopHeight: CGFloat

    private var intensity: Double {
        min(1, max(0.15, appearance.opacity + (useLiquidGlass ? 0.08 : 0)))
    }

    private var variant: LiquidGlassVariant { appearance.glassVariant }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .opacity(useLiquidGlass ? 1 : 0)
                    shape.fill(glassTint)
                        .opacity(useLiquidGlass ? 1 : 0)
                    shape.fill(appearance.theme.background.opacity(appearance.opacity))
                        .opacity(useLiquidGlass ? 0 : 1)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.stroke(borderGradient, lineWidth: useLiquidGlass ? 0.8 : 0.6)
            }
            .overlay(alignment: .top) {
                if solidTopHeight > 0 {
                    Rectangle()
                        .fill(OverlayPalette.camera)
                        .frame(height: solidTopHeight + (useLiquidGlass ? 1 : 2))
                        .frame(maxWidth: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: OverlayPalette.camera.opacity(useLiquidGlass ? (variant == .tinted ? 0.28 : 0.18) : 0.35),
                radius: useLiquidGlass ? 12 : 8,
                y: useLiquidGlass ? 4 : 3
            )
            .animation(nil, value: useLiquidGlass)
            .animation(nil, value: variant)
    }

    private var glassTint: LinearGradient {
        LinearGradient(
            colors: [
                appearance.theme.foreground.opacity(variant == .clear ? 0.18 : 0.10),
                appearance.theme == .classic ? OverlayPalette.ink.opacity(0.02) : appearance.theme.background.opacity(0.52),
                appearance.theme.desktopBackground.opacity(
                    variant == .tinted
                        ? 0.55 + intensity * 0.32
                        : 0.50 + intensity * 0.24
                )
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var borderGradient: LinearGradient {
        if useLiquidGlass {
            return LinearGradient(
                colors: [
                    OverlayPalette.ink.opacity(variant == .clear ? 0.4 : 0.28),
                    OverlayPalette.ink.opacity(0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [appearance.theme.foreground.opacity(0.08), appearance.theme.foreground.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
#endif
