import AppKit
import SwiftUI
import LyrinotchCore

/// A static instance of the real overlay; preview controls never change playback or placement.
struct OverlayAppearancePreview: View {
    let appearance: OverlayAppearance
    let usesArtworkColor: Bool
    let artwork: NSImage?
    let artworkAccent: Color?
    let islandExtraWidth: CGFloat

    @State private var presentation: OverlayPresentationStyle = .notchIsland
    @State private var mode: IslandMode = .expanded

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L10n.t("preview.presentation"), selection: $presentation) {
                Text(OverlayPresentationStyle.notchIsland.localizedName)
                    .tag(OverlayPresentationStyle.notchIsland)
                Text(OverlayPresentationStyle.floatingHUD.localizedName)
                    .tag(OverlayPresentationStyle.floatingHUD)
            }
            .pickerStyle(.segmented)

            Picker(L10n.t("preview.mode"), selection: $mode) {
                ForEach(IslandMode.allCases, id: \.self) { mode in
                    Text(mode.localizedName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            previewCanvas

            SettingsHelpText(L10n.t(artwork == nil ? "preview.sample_help" : "preview.artwork_help"))
            if usesArtworkColor && artworkAccent == nil {
                SettingsHelpText(L10n.t("preview.artwork_unavailable"), tone: .tertiary)
            }
        }
    }

    private var previewCanvas: some View {
        GeometryReader { geometry in
            let layout = OverlayAppearancePreviewLayout(
                presentation: presentation,
                mode: mode,
                islandExtraWidth: islandExtraWidth,
                showAdjacentLines: appearance.showAdjacentLines,
                fontSize: appearance.fontSize,
                showTimingControls: appearance.showTimingControls
            )
            let scale = layout.scaleToFit(geometry.size)

            overlay(presentation: presentation, mode: mode)
                .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)
                .scaleEffect(scale, anchor: .top)
                .frame(
                    width: layout.canvasSize.width * scale,
                    height: layout.canvasSize.height * scale,
                    alignment: .top
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.t("accessibility.appearance_preview"))
                .transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
        }
        .frame(height: mode == .expanded ? 220 : 88)
        .padding(.top, 8)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        }
    }

    /// All player callbacks retain their nil defaults; playback and progress stay frozen.
    func overlay(presentation: OverlayPresentationStyle, mode: IslandMode) -> NotchOverlayView {
        NotchOverlayView(
            track: Track(
                id: nil,
                name: L10n.t("preview.track_title"),
                artist: "",
                album: nil,
                duration: 180,
                position: 45,
                isPlaying: true
            ),
            lines: [
                LyricLine(time: 0, text: L10n.t("preview.previous_lyric")),
                LyricLine(time: 30, text: L10n.t("preview.current_lyric")),
                LyricLine(time: 60, text: L10n.t("preview.next_lyric"))
            ],
            position: 45,
            appearance: appearance,
            islandMode: mode,
            deviceNotchSize: OverlayAppearancePreviewLayout.deviceNotchSize,
            hasPhysicalNotch: presentation == .notchIsland,
            presentationStyle: presentation,
            artwork: artwork,
            lyricAccent: usesArtworkColor ? artworkAccent : nil,
            islandExtraWidth: islandExtraWidth,
            isPresentationActive: false
        )
    }
}

/// Fits the drawn shell and its shadow, without the production panel's unused animation canvas.
struct OverlayAppearancePreviewLayout {
    static let deviceNotchSize = CGSize(width: 180, height: 32)
    let canvasSize: CGSize

    init(
        presentation: OverlayPresentationStyle,
        mode: IslandMode,
        islandExtraWidth: CGFloat,
        showAdjacentLines: Bool,
        fontSize: Double = 15,
        showTimingControls: Bool = false
    ) {
        var size = IslandVisualGeometry.visualSize(
            presentation: presentation,
            mode: mode,
            deviceNotch: Self.deviceNotchSize,
            islandExtraWidth: islandExtraWidth,
            showAdjacentLines: showAdjacentLines,
            fontSize: fontSize,
            showTimingControls: showTimingControls
        )
        if presentation == .notchIsland {
            // Expanded shell padding is already included in the shared geometry.
            size.height += mode == .collapsed ? 2 : 0
        } else if mode == .collapsed {
            // The renderer permits 320pt of lyric text plus 98pt of artwork/activity chrome.
            size.width = min(520, 418 + IslandVisualGeometry.clampedExtraWidth(islandExtraWidth))
        }
        canvasSize = CGSize(width: size.width + 32, height: size.height + 24)
    }

    func scaleToFit(_ availableSize: CGSize) -> CGFloat {
        max(0, min(1, availableSize.width / canvasSize.width, availableSize.height / canvasSize.height))
    }
}
