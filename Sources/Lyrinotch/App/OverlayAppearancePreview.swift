import AppKit
import SwiftUI
import LyrinotchCore

/// The only synthetic word timeline. Production highlighting always uses source timestamps.
enum WordTimingSample {
    static let start: TimeInterval = 43
    static let still: TimeInterval = 45

    static var line: LyricLine {
        let text = L10n.t("preview.current_lyric")
        let characters = Array(text)
        let offsets = characters.indices.filter { index in
            !characters[index].isWhitespace && (index == 0 || characters[index - 1].isWhitespace)
        }
        let boundaries = offsets.count > 1 ? offsets : Array(characters.indices)
        let timings = boundaries.enumerated().map { step, offset in
            LyricWordTiming(time: start + 0.25 + 3.6 * Double(step) / Double(boundaries.count),
                            characterOffset: offset)
        }
        return LyricLine(time: 30, text: text, wordTimings: timings)
    }
}

/// Preview controls never change playback or placement.
struct OverlayAppearancePreview: View {
    let appearance: OverlayAppearance
    let usesArtworkColor: Bool
    let artwork: NSImage?
    let artworkAccent: Color?
    let islandExtraWidth: CGFloat
    var showsTranslation = false

    var presentation: OverlayPresentationStyle = .notchIsland
    var mode: IslandMode = .expanded
    var samplePosition = WordTimingSample.still

    var body: some View {
        GeometryReader { geometry in
            let layout = OverlayAppearancePreviewLayout(
                presentation: presentation,
                mode: mode,
                islandExtraWidth: islandExtraWidth,
                showAdjacentLines: appearance.showAdjacentLines,
                fontSize: appearance.fontSize,
                showTimingControls: appearance.showTimingControls,
                showsTranslation: showsTranslation,
                collapsedLyricText: L10n.t("preview.current_lyric")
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
    }

    /// All player callbacks retain their nil defaults.
    func overlay(presentation: OverlayPresentationStyle, mode: IslandMode) -> NotchOverlayView {
        NotchOverlayView(
            track: Track(
                id: nil,
                name: L10n.t("preview.track_title"),
                artist: "",
                album: nil,
                duration: 180,
                position: samplePosition,
                isPlaying: true
            ),
            lines: [
                LyricLine(time: 0, text: L10n.t("preview.previous_lyric")),
                WordTimingSample.line,
                LyricLine(time: 60, text: L10n.t("preview.next_lyric"))
            ],
            position: samplePosition,
            appearance: appearance,
            islandMode: mode,
            deviceNotchSize: OverlayAppearancePreviewLayout.deviceNotchSize,
            hasPhysicalNotch: presentation == .notchIsland,
            presentationStyle: presentation,
            artwork: artwork,
            lyricAccent: usesArtworkColor ? artworkAccent : nil,
            islandExtraWidth: islandExtraWidth,
            translationText: showsTranslation ? L10n.t("preview.translated_lyric") : nil,
            isPresentationActive: false,
            reservesTranslationSpace: showsTranslation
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
        fontSize: Double = OverlayAppearance.defaultFontSize,
        showTimingControls: Bool = false,
        showsTranslation: Bool = false,
        collapsedLyricText: String? = nil
    ) {
        let collapsedLayout = IslandVisualGeometry.collapsedNotchLyricLayout(
            text: collapsedLyricText, deviceNotch: Self.deviceNotchSize,
            islandExtraWidth: islandExtraWidth, fontSize: fontSize
        )
        let size = IslandVisualGeometry.visualSize(
            presentation: presentation,
            mode: mode,
            deviceNotch: Self.deviceNotchSize,
            islandExtraWidth: islandExtraWidth,
            showAdjacentLines: showAdjacentLines,
            hasTranslation: showsTranslation,
            fontSize: fontSize,
            showTimingControls: showTimingControls,
            collapsedNotchLyricHeight: collapsedLayout.height
        )
        canvasSize = CGSize(width: size.width + 32, height: size.height + 24)
    }

    func scaleToFit(_ availableSize: CGSize) -> CGFloat {
        max(0, min(1, availableSize.width / canvasSize.width, availableSize.height / canvasSize.height))
    }
}
