import AppKit
import CoreText

/// Drawn island size shared by `NotchOverlayView` and `NotchOverlayController` hit-testing.
///
/// Keeping one formula prevents the pill from outgrowing the hit rect (missed edge clicks)
/// or undersizing the expanded body (lyrics/scrubber clipping).
public enum IslandVisualGeometry: Sendable {
    public static let collapsedLyricLipHeight: CGFloat = 26
    static let collapsedNotchLyricHorizontalInset: CGFloat = 12
    static let collapsedNotchBottomPadding: CGFloat = 2

    public struct CollapsedNotchLyricLayout: Sendable {
        public let fontSize: CGFloat
        public let lineCount: Int
        public let height: CGFloat
    }

    public static func collapsedNotchLyricLayout(
        text: String?,
        deviceNotch: CGSize,
        islandExtraWidth: CGFloat,
        fontSize: Double
    ) -> CollapsedNotchLyricLayout {
        let pointSize = max(12, min(17, fontSize * 0.8))
        let availableWidth = closedNotchTotalWidth(deviceNotch: deviceNotch, islandExtraWidth: islandExtraWidth)
            - collapsedNotchLyricHorizontalInset * 2
        var lineCount = 1
        if let text, !text.isEmpty {
            let lyric = NSAttributedString(
                string: text,
                attributes: [.font: NSFont.systemFont(ofSize: pointSize, weight: .semibold)]
            )
            let typesetter = CTTypesetterCreateWithAttributedString(lyric)
            let firstBreak = CTTypesetterSuggestLineBreak(typesetter, 0, availableWidth)
            if firstBreak < lyric.length {
                let secondLength = CTTypesetterSuggestLineBreak(typesetter, firstBreak, availableWidth)
                lineCount = firstBreak + secondLength < lyric.length ? 3 : 2
            }
        }
        return CollapsedNotchLyricLayout(
            fontSize: pointSize,
            lineCount: lineCount,
            height: lineCount == 1 ? collapsedLyricLipHeight : ceil(pointSize * 1.4) * CGFloat(lineCount) + 4
        )
    }

    public static let mediaCapsuleHeight: CGFloat = 44
    static let recoveryActionsHeight: CGFloat = 44
    /// Floating card top padding above the capsule.
    public static let floatingTopPadding: CGFloat = 10
    /// Expanded floating vertical padding (top + bottom).
    public static let floatingExpandedVerticalPadding: CGFloat = 28
    public static let maxIslandExtraWidth: CGFloat = 120
    public static let maxExpandedWidth: CGFloat = 680
    public static let maxFloatingExpandedContentWidth: CGFloat = 560

    public static func clampedExtraWidth(_ value: CGFloat) -> CGFloat {
        min(maxIslandExtraWidth, max(0, value))
    }

    public static func closedNotchWidth(deviceNotch: CGSize) -> CGFloat {
        max(140, deviceNotch.width)
    }

    public static func closedNotchHeight(deviceNotch: CGSize) -> CGFloat {
        max(28, deviceNotch.height)
    }

    public static func notchWingArtSize(deviceNotch: CGSize) -> CGFloat {
        max(18, min(26, closedNotchHeight(deviceNotch: deviceNotch) - 4))
    }

    public static func notchWingWidth(deviceNotch: CGSize) -> CGFloat {
        max(40, notchWingArtSize(deviceNotch: deviceNotch) + 16)
    }

    /// Expanded body budget: header + lyrics ± adjacent/translation + scrubber + transport.
    ///
    /// Keep the common no-translation state compact. Translation gets its own
    /// allowance instead of leaving that space empty for every track.
    public static func expandedBodyHeight(
        presentation: OverlayPresentationStyle = .notchIsland,
        showAdjacentLines: Bool,
        hasTranslation: Bool = false,
        fontSize: Double = OverlayAppearance.defaultFontSize,
        showTimingControls: Bool = false,
        showsRecoveryActions: Bool = false
    ) -> CGFloat {
        // Header (42), content padding (20), row gaps (20), scrubber (32),
        // and transport buttons (34). The text slot must not borrow this space.
        expandedLyricHeight(presentation: presentation, showAdjacentLines: showAdjacentLines,
                            hasTranslation: hasTranslation, fontSize: fontSize) + 148
            + (showTimingControls ? 44 : 0)
            + (showsRecoveryActions ? recoveryActionsHeight : 0)
    }

    /// Reserve the larger of the lyric stack and the three-row interlude.
    /// The same slot is used before/after a lyric starts, keeping controls steady.
    public static func expandedLyricHeight(
        presentation: OverlayPresentationStyle = .notchIsland,
        showAdjacentLines: Bool,
        hasTranslation: Bool = false,
        fontSize: Double = OverlayAppearance.defaultFontSize
    ) -> CGFloat {
        let font = CGFloat(min(24, max(12, fontSize)))
        let primary = expandedPrimaryLyricHeight(presentation: presentation, fontSize: font)
        let adjacent = showAdjacentLines ? font * 0.9 * 2 + 12 : 0
        let translation = hasTranslation ? ceil(max(11, font * 0.72) * 1.4) * 2 + 6 : 0
        let interlude = ceil(max(22, font * 1.35) * 1.4)
            + ceil(max(15, font * 0.95) * 1.4)
            + ceil(max(12, font * 0.72) * 1.4) + 20
        return ceil(max(88, interlude, primary + adjacent + translation))
    }

    static func expandedPrimaryLyricLineLimit(for presentation: OverlayPresentationStyle) -> Int {
        presentation == .notchIsland ? 3 : 2
    }

    static func expandedPrimaryLyricHeight(presentation: OverlayPresentationStyle, fontSize: Double) -> CGFloat {
        ceil(fontSize * 1.08 * 1.4) * CGFloat(expandedPrimaryLyricLineLimit(for: presentation))
    }

    public static func closedNotchTotalWidth(
        deviceNotch: CGSize,
        islandExtraWidth: CGFloat
    ) -> CGFloat {
        let extra = clampedExtraWidth(islandExtraWidth)
        return closedNotchWidth(deviceNotch: deviceNotch)
            + notchWingWidth(deviceNotch: deviceNotch) * 2
            + extra
    }

    public static func openedNotchWidth(
        deviceNotch: CGSize,
        islandExtraWidth: CGFloat
    ) -> CGFloat {
        let extra = clampedExtraWidth(islandExtraWidth)
        let housing = closedNotchWidth(deviceNotch: deviceNotch)
        return min(maxExpandedWidth, max(housing + 240, 460) + extra)
    }

    /// A fixed width keeps the visible capsule and its hit area aligned across lyric changes.
    public static func floatingCollapsedMaxWidth(islandExtraWidth: CGFloat) -> CGFloat {
        320 + clampedExtraWidth(islandExtraWidth)
    }

    public static func floatingExpandedWidth(islandExtraWidth: CGFloat) -> CGFloat {
        min(600, maxFloatingExpandedContentWidth) + clampedExtraWidth(islandExtraWidth)
    }

    /// Visual island size used for hover / click / `hitTest` (must match the drawn shell).
    public static func visualSize(
        presentation: OverlayPresentationStyle,
        mode: IslandMode,
        deviceNotch: CGSize,
        islandExtraWidth: CGFloat,
        showAdjacentLines: Bool,
        hasTranslation: Bool = false,
        fontSize: Double = OverlayAppearance.defaultFontSize,
        showTimingControls: Bool = false,
        showsRecoveryActions: Bool = false,
        collapsedNotchLyricHeight: CGFloat = collapsedLyricLipHeight
    ) -> CGSize {
        let extra = clampedExtraWidth(islandExtraWidth)
        let body = expandedBodyHeight(
            presentation: presentation,
            showAdjacentLines: showAdjacentLines,
            hasTranslation: hasTranslation,
            fontSize: fontSize,
            showTimingControls: showTimingControls,
            showsRecoveryActions: showsRecoveryActions
        )
        switch presentation {
        case .notchIsland:
            let housingH = closedNotchHeight(deviceNotch: deviceNotch)
            switch mode {
            case .collapsed:
                return CGSize(
                    width: closedNotchTotalWidth(deviceNotch: deviceNotch, islandExtraWidth: extra),
                    height: housingH + collapsedNotchLyricHeight + collapsedNotchBottomPadding
                )
            case .expanded:
                return CGSize(
                    width: openedNotchWidth(deviceNotch: deviceNotch, islandExtraWidth: extra) + 16,
                    height: housingH + body + 16
                )
            }
        case .floatingHUD:
            switch mode {
            case .collapsed:
                return CGSize(
                    width: floatingCollapsedMaxWidth(islandExtraWidth: extra),
                    height: floatingTopPadding + mediaCapsuleHeight
                )
            case .expanded:
                // The view's body frame includes its vertical padding.
                return CGSize(
                    width: floatingExpandedWidth(islandExtraWidth: extra),
                    height: floatingTopPadding + body + 20
                )
            }
        }
    }

    /// Transparent panel canvas fits the expanded island and its shadow.
    public static func contentSize(
        presentation: OverlayPresentationStyle,
        deviceNotch: CGSize,
        islandExtraWidth: CGFloat,
        showAdjacentLines: Bool,
        hasTranslation: Bool = false,
        fontSize: Double = OverlayAppearance.defaultFontSize,
        showTimingControls: Bool = false,
        showsRecoveryActions: Bool = false
    ) -> CGSize {
        let expanded = visualSize(
            presentation: presentation,
            mode: .expanded,
            deviceNotch: deviceNotch,
            islandExtraWidth: islandExtraWidth,
            showAdjacentLines: showAdjacentLines,
            hasTranslation: hasTranslation,
            fontSize: fontSize,
            showTimingControls: showTimingControls,
            showsRecoveryActions: showsRecoveryActions
        )
        // Margin for the shadow without resizing the NSPanel on expand.
        let padW: CGFloat = 24
        let padH: CGFloat = 28
        switch presentation {
        case .notchIsland:
            return CGSize(
                width: expanded.width + padW,
                height: max(420, expanded.height + padH)
            )
        case .floatingHUD:
            return CGSize(
                width: expanded.width + padW,
                height: max(400, expanded.height + padH)
            )
        }
    }
}
