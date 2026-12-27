import AppKit
import Foundation

#if canImport(SwiftUI)
import SwiftUI

/// Lyrics overlay: notch-island on notched MacBooks, floating HUD elsewhere.
public struct NotchOverlayView: View {
    public var track: Track
    public var lines: [LyricLine]
    public var position: TimeInterval
    public var lyricsAvailability: LyricsAvailability
    public var appearance: OverlayAppearance
    public var statusMessage: String?
    public var islandMode: IslandMode
    public var deviceNotchSize: CGSize
    public var hasPhysicalNotch: Bool
    public var presentationStyle: OverlayPresentationStyle
    /// 「維持展開」— hide collapse chrome so the lock cannot be dismissed by X.
    public var expandLocked: Bool
    public var playerSource: MusicPlayerSource?
    public var artwork: NSImage?
    /// Optional accent for primary lyrics (from album art).
    public var lyricAccent: Color?
    /// Extra width (pt) added to collapsed / expanded island.
    public var islandExtraWidth: CGFloat
    /// Optional translation under the primary line.
    public var translationText: String?
    /// Fetch in progress (show loading placeholder).
    public var isLoadingLyrics: Bool
    /// Compact status for sync / calibration (expanded island).
    public var syncStatusText: String?
    /// Per-track offset seconds currently applied (for chip label).
    public var trackOffsetSeconds: Double
    /// Whether a saved automatic/manual per-track correction exists, including 0.0s.
    public var hasTrackOffset: Bool
    public var isPresentationActive: Bool
    public var reservesTranslationSpace: Bool
    public var recoveryActions: [LyricsRecoveryAction]
    public var isImportingLyrics: Bool

    public var onToggleExpand: (() -> Void)?
    public var onPlayPause: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onPrevious: (() -> Void)?
    public var onSeek: ((TimeInterval) -> Void)?
    public var onRefreshLyrics: (() -> Void)?
    /// Per-track nudge: positive = lyrics late (show later lines sooner).
    public var onNudgeTrackOffset: ((Double) -> Void)?
    public var onResetTrackOffset: (() -> Void)?
    public var onToggleTimingControls: (() -> Void)?
    public var onRecoverLyrics: ((LyricsRecoveryAction) -> Void)?

    @State private var scrubFraction: Double?
    @State private var isScrubbing = false
    @State private var expandedLyricLayout = ExpandedLyricLayout()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        track: Track,
        lines: [LyricLine],
        position: TimeInterval,
        lyricsAvailability: LyricsAvailability = .synced,
        appearance: OverlayAppearance = .default,
        statusMessage: String? = nil,
        islandMode: IslandMode = .collapsed,
        deviceNotchSize: CGSize = CGSize(width: 180, height: 32),
        hasPhysicalNotch: Bool = true,
        presentationStyle: OverlayPresentationStyle = .notchIsland,
        expandLocked: Bool = false,
        playerSource: MusicPlayerSource? = nil,
        artwork: NSImage? = nil,
        lyricAccent: Color? = nil,
        islandExtraWidth: CGFloat = 0,
        translationText: String? = nil,
        isLoadingLyrics: Bool = false,
        syncStatusText: String? = nil,
        trackOffsetSeconds: Double = 0,
        hasTrackOffset: Bool = false,
        isPresentationActive: Bool = true,
        onToggleExpand: (() -> Void)? = nil,
        onPlayPause: (() -> Void)? = nil,
        onNext: (() -> Void)? = nil,
        onPrevious: (() -> Void)? = nil,
        onSeek: ((TimeInterval) -> Void)? = nil,
        onRefreshLyrics: (() -> Void)? = nil,
        onNudgeTrackOffset: ((Double) -> Void)? = nil,
        onResetTrackOffset: (() -> Void)? = nil,
        onToggleTimingControls: (() -> Void)? = nil,
        reservesTranslationSpace: Bool = false,
        recoveryActions: [LyricsRecoveryAction] = [],
        isImportingLyrics: Bool = false,
        onRecoverLyrics: ((LyricsRecoveryAction) -> Void)? = nil
    ) {
        self.track = track
        self.lines = lines
        self.position = position
        self.lyricsAvailability = lyricsAvailability
        self.appearance = appearance
        self.statusMessage = statusMessage
        self.islandMode = islandMode
        self.deviceNotchSize = deviceNotchSize
        self.hasPhysicalNotch = hasPhysicalNotch
        self.presentationStyle = presentationStyle
        self.expandLocked = expandLocked
        self.playerSource = playerSource
        self.artwork = artwork
        self.lyricAccent = lyricAccent
        self.islandExtraWidth = max(0, islandExtraWidth)
        self.translationText = translationText
        self.isLoadingLyrics = isLoadingLyrics
        self.syncStatusText = syncStatusText
        self.trackOffsetSeconds = trackOffsetSeconds
        self.hasTrackOffset = hasTrackOffset
        self.isPresentationActive = isPresentationActive
        self.onToggleExpand = onToggleExpand
        self.onPlayPause = onPlayPause
        self.onNext = onNext
        self.onPrevious = onPrevious
        self.onSeek = onSeek
        self.onRefreshLyrics = onRefreshLyrics
        self.onNudgeTrackOffset = onNudgeTrackOffset
        self.onResetTrackOffset = onResetTrackOffset
        self.onToggleTimingControls = onToggleTimingControls
        self.reservesTranslationSpace = reservesTranslationSpace
        self.recoveryActions = recoveryActions
        self.isImportingLyrics = isImportingLyrics
        self.onRecoverLyrics = onRecoverLyrics
    }

    private var isExpanded: Bool { islandMode == .expanded }
    private var isNotch: Bool { presentationStyle == .notchIsland }

    private var lyricFade: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }

    private var lyricTransition: AnyTransition {
        reduceMotion ? .identity : .opacity
    }

    public var body: some View {
        Group {
            if isNotch {
                notchIslandChrome
            } else {
                floatingHUDChrome
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Notch island (MacBook with camera housing)

    private var closedNotchWidth: CGFloat {
        IslandVisualGeometry.closedNotchWidth(deviceNotch: deviceNotchSize)
    }
    /// Hardware camera strip height — top band of the welded island.
    private var closedNotchHeight: CGFloat {
        IslandVisualGeometry.closedNotchHeight(deviceNotch: deviceNotchSize)
    }

    /// Lyric lip hanging under the camera housing (collapsed notch).
    private var collapsedNotchLyricLayout: IslandVisualGeometry.CollapsedNotchLyricLayout {
        IslandVisualGeometry.collapsedNotchLyricLayout(
            text: isExpanded || isLoadingLyrics || isImportingLyrics ? nil : primaryText,
            deviceNotch: deviceNotchSize,
            islandExtraWidth: islandExtraWidth,
            fontSize: appearance.fontSize
        )
    }

    /// Floating Live Activity capsule height (non-notch only).
    private var mediaCapsuleHeight: CGFloat {
        IslandVisualGeometry.mediaCapsuleHeight
    }

    private var showLeadingActivity: Bool {
        !track.name.isEmpty
    }

    /// Album art in the right wing beside the camera housing.
    private var notchWingArtSize: CGFloat {
        IslandVisualGeometry.notchWingArtSize(deviceNotch: deviceNotchSize)
    }

    /// Left / right ear width outside the physical camera housing.
    private var notchWingWidth: CGFloat {
        IslandVisualGeometry.notchWingWidth(deviceNotch: deviceNotchSize)
    }

    /// Collapsed island width: camera + left EQ wing + right art wing.
    /// Lyric lip below can be slightly wider, but chrome follows this.
    private var closedTotalWidth: CGFloat {
        if isNotch {
            return IslandVisualGeometry.closedNotchTotalWidth(
                deviceNotch: deviceNotchSize,
                islandExtraWidth: islandExtraWidth
            )
        }
        return IslandVisualGeometry.floatingCollapsedMaxWidth(islandExtraWidth: islandExtraWidth)
    }

    private var openedWidth: CGFloat {
        IslandVisualGeometry.openedNotchWidth(
            deviceNotch: deviceNotchSize,
            islandExtraWidth: islandExtraWidth
        )
    }

    private func primaryLyric(_ text: String) -> Text {
        var prefix: String?
        if appearance.highlightsWords, !isLoadingLyrics, !isImportingLyrics,
           let index = activeIndex, lines[index].hasWordTiming, text == primaryText {
            prefix = lines[index].highlightedPrefix(at: position)
        }
        return appearance.theme.lyric(text, highlightedPrefix: prefix, ink: lyricAccent ?? appearance.theme.foreground)
    }

    // MARK: Collapsed typography

    private var collapsedBaseFontSize: CGFloat {
        max(11, min(15, CGFloat(appearance.fontSize) * 0.72))
    }

    private var topRadius: CGFloat { isExpanded ? 12 : 6 }
    private var bottomRadius: CGFloat { isExpanded ? 28 : 16 }

    private var notchShape: NotchShape {
        NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
    }

    private var islandWidth: CGFloat {
        isExpanded ? openedWidth : closedTotalWidth
    }

    /// Expanded body budget (title + lyrics ± adjacent + scrubber with end times + transport).
    /// Must be tall enough — a too-small fixed height + `.clipped()` stacks lyrics on the progress bar.
    private var expandedBodyHeight: CGFloat {
        IslandVisualGeometry.expandedBodyHeight(
            presentation: presentationStyle,
            showAdjacentLines: appearance.showAdjacentLines,
            hasTranslation: hasTranslationSpace,
            fontSize: appearance.fontSize,
            showTimingControls: appearance.showTimingControls,
            showsRecoveryActions: !recoveryActions.isEmpty
        )
    }

    private var hasTranslationSpace: Bool {
        reservesTranslationSpace || translationText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Expanded notch uses Liquid Glass on the drop-down only.
    private var notchUsesLiquidGlass: Bool {
        appearance.usesLiquidGlass(for: .notchIsland) && isExpanded
    }

    private var notchIslandChrome: some View {
        let lyricLayout = collapsedNotchLyricLayout
        return ZStack(alignment: .top) {
            VStack(spacing: 0) {
                // Top band always present (wings ↔ quiet camera cap).
                ZStack {
                    notchWingsRow
                        .opacity(isExpanded ? 0 : 1)
                    notchCapRow
                        .opacity(isExpanded ? 1 : 0)
                }
                .frame(height: closedNotchHeight)

                // Keep the collapsed lyric anchored just below the camera.
                collapsedLyricLip(layout: lyricLayout)
                    .frame(height: isExpanded ? 0 : lyricLayout.height)
                    .opacity(isExpanded ? 0 : 1)
                    .accessibilityHidden(isExpanded)
                    .clipped()

                // Expanded layout shares its dimensions with the AppKit hit area.
                VStack(spacing: 0) {
                    expandedHeader
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    expandedContent
                }
                .frame(height: isExpanded ? expandedBodyHeight : 0, alignment: .top)
                .opacity(isExpanded ? 1 : 0)
                .accessibilityHidden(!isExpanded)
                .allowsHitTesting(isExpanded)
                .clipped()
            }
            .frame(width: islandWidth, alignment: .top)
            .padding(.horizontal, isExpanded ? 8 : 0)
            .padding(.bottom, isExpanded ? 16 : IslandVisualGeometry.collapsedNotchBottomPadding)
            .modifier(SurfaceChrome(
                shape: notchShape,
                appearance: appearance,
                useLiquidGlass: notchUsesLiquidGlass,
                // Do NOT paint a full-width solid band here — it used to cover EQ + art.
                // Camera zone black is drawn inside the top row only (center).
                solidTopHeight: 0
            ))
            .contentShape(notchShape)
            .animation(nil, value: appearance.liquidGlassOnNotch)
            .animation(nil, value: appearance.glassVariant)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
    }

    /// Top band: EQ left · camera middle · album art right.
    private var notchWingsRow: some View {
        HStack(spacing: 0) {
            // Left wing — equalizer beside the camera.
            PlaybackActivityIndicator(
                isPlaying: track.isPlaying,
                isActive: true,
                compact: true,
                isAnimating: isPresentationActive && !isExpanded
            )
            .opacity(0.6)
            .frame(width: notchWingWidth, height: closedNotchHeight)

            // Physical camera zone only — solid black, not the wings.
            OverlayPalette.camera
                .frame(maxWidth: .infinity)
                .frame(minWidth: max(80, closedNotchWidth * 0.55))
                .frame(height: closedNotchHeight)

            // Right wing — album art (always draw a tile; placeholder if no artwork yet).
            albumArtView(size: notchWingArtSize)
                .frame(width: notchWingWidth, height: closedNotchHeight)
                // Keep art above any housing chrome / shadows.
                .zIndex(1)
        }
    }

    /// Lyric text hanging under the camera housing (not between the wings).
    private func collapsedLyricLip(layout: IslandVisualGeometry.CollapsedNotchLyricLayout) -> some View {
        ZStack {
            primaryLyric(collapsedLabel)
                .font(.system(size: layout.fontSize, weight: .semibold))
                .lineLimit(layout.lineCount)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .id(collapsedLabel)
                .transition(lyricTransition)
        }
        .padding(.horizontal, IslandVisualGeometry.collapsedNotchLyricHorizontalInset)
        .padding(.bottom, 4)
        .animation(lyricFade, value: collapsedLabel)
        .animation(lyricFade, value: lyricAccent != nil)
    }

    // MARK: - Floating HUD (no notch)

    private var floatingWidth: CGFloat {
        if isExpanded {
            return IslandVisualGeometry.floatingExpandedWidth(islandExtraWidth: islandExtraWidth)
        }
        return closedTotalWidth
    }

    private static let floatingCardInset: CGFloat = 16
    private var expandedContentInset: CGFloat { isNotch ? 18 : 10 }

    private var floatingHUDChrome: some View {
        VStack {
            floatingCard
                .padding(.top, 10)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var floatingShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isExpanded ? 22 : mediaCapsuleHeight / 2, style: .continuous)
    }

    private var floatingCard: some View {
        VStack(spacing: 0) {
            mediaLiveActivityCapsule
                .frame(height: isExpanded ? 0 : mediaCapsuleHeight)
                .opacity(isExpanded ? 0 : 1)
                .accessibilityHidden(isExpanded)
                .clipped()

            VStack(spacing: 10) {
                expandedHeader
                expandedContent
            }
            .padding(.horizontal, Self.floatingCardInset)
            .padding(.vertical, isExpanded ? 14 : 0)
            // Match notch: keep room for adjacent lyrics + scrubber + transport.
            .frame(height: isExpanded ? expandedBodyHeight + 20 : 0, alignment: .top)
            .opacity(isExpanded ? 1 : 0)
            .accessibilityHidden(!isExpanded)
            .allowsHitTesting(isExpanded)
            .clipped()
        }
        .frame(width: floatingWidth)
        .modifier(SurfaceChrome(
            shape: floatingShape,
            appearance: appearance,
            useLiquidGlass: appearance.usesLiquidGlass(for: .floatingHUD),
            solidTopHeight: 0
        ))
        .contentShape(floatingShape)
        .animation(nil, value: appearance.liquidGlassOnFloating)
        .animation(nil, value: appearance.glassVariant)
    }

    /// Floating collapsed row: [EQ] [lyric] [album art] (chrome is on the parent card).
    private var mediaLiveActivityCapsule: some View {
        HStack(spacing: 10) {
            PlaybackActivityIndicator(
                isPlaying: track.isPlaying,
                isActive: showLeadingActivity,
                compact: true,
                isAnimating: isPresentationActive && !isExpanded
            )
            .frame(width: 20, alignment: .leading)

            ZStack {
                primaryLyric(collapsedLabel)
                    .font(.system(size: collapsedBaseFontSize, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .id(collapsedLabel)
                    .transition(lyricTransition)
            }
            .animation(lyricFade, value: collapsedLabel)

            albumArtView(size: 30)
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .frame(maxWidth: .infinity)
        .frame(height: mediaCapsuleHeight)
    }

    // MARK: - Shared body pieces

    /// Expanded-only: quiet strip under the physical camera (no important text).
    private var notchCapRow: some View {
        OverlayPalette.camera
            .frame(width: closedNotchWidth, height: closedNotchHeight)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    /// Fully visible below the camera housing when expanded.
    private var expandedHeader: some View {
        HStack(spacing: 10) {
            albumArtView(size: isNotch ? 32 : 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                if appearance.showTrackTitle {
                    Text(track.name.isEmpty ? track.displayTitle : track.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OverlayPalette.ink)
                        .lineLimit(1)
                    if !track.name.isEmpty, !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(OverlayPalette.muted)
                            .lineLimit(1)
                    }
                }
                if let playerSource, !appearance.showTrackTitle || track.artist.isEmpty {
                    sourceBadge(playerSource)
                }
            }

            Spacer(minLength: 4)
            headerTrailingButtons
        }
    }

    @ViewBuilder
    private var headerTrailingButtons: some View {
        HStack(spacing: 4) {
            if !recoveryActions.contains(.retry) {
                Button {
                    onRefreshLyrics?()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(OverlayPalette.muted)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(OverlayPalette.ink.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(OverlayButtonStyle())
                .help(L10n.t("overlay.refresh_lyrics"))
                .accessibilityLabel(L10n.t("overlay.refresh_lyrics"))
                .disabled(isLoadingLyrics || isImportingLyrics)
            }

            if !expandLocked {
                Button {
                    onToggleExpand?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(OverlayPalette.ink.opacity(0.5))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(OverlayPalette.ink.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(OverlayButtonStyle())
                .help(L10n.t("overlay.collapse"))
                .accessibilityLabel(L10n.t("overlay.collapse"))
            }
        }
    }

    private func albumArtView(size: CGFloat) -> some View {
        let corner = size * 0.28
        return ZStack {
            // Always paint a visible tile so the wing never looks empty.
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(OverlayPalette.ink.opacity(0.14))

            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(OverlayPalette.ink.opacity(0.75))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(OverlayPalette.ink.opacity(0.28), lineWidth: 0.7)
        )
        // Force refresh when artwork arrives (NSImage identity can be sticky).
        .id(artwork.map { ObjectIdentifier($0) } ?? ObjectIdentifier(NSNull()))
    }

    private func sourceBadge(_ source: MusicPlayerSource) -> some View {
        Text(source.shortBadge)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(OverlayPalette.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(OverlayPalette.ink.opacity(0.1)))
    }

    private var collapsedLabel: String {
        if isImportingLyrics { return L10n.t("lrc_import.reading") }
        if isLoadingLyrics { return L10n.t("status.loading_lyrics") }
        if let primaryText { return primaryText }
        // Instrumental gap / empty LRC beat: keep the pill informative, not blank.
        if isInstrumentalGap {
            if let countdown = upcomingCountdownText {
                return L10n.t("lyrics.interlude_countdown_short", countdown)
            }
            return L10n.t("lyrics.interlude_short")
        }
        if let statusMessage, !statusMessage.isEmpty { return statusMessage }
        if lyricsAvailability == .plain { return L10n.t("status.unsynced") }
        if lyricsAvailability == .skipped, !recoveryActions.isEmpty { return L10n.t("status.not_found") }
        return "…"
    }

    private var expandedContent: some View {
        VStack(spacing: 10) {
            lyricArea

            progressScrubber
                .fixedSize(horizontal: false, vertical: true)

            transportBar
                .fixedSize(horizontal: false, vertical: true)

            if appearance.showTimingControls {
                timingControls
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, expandedContentInset)
        .padding(.top, isNotch ? 10 : 8)
        .padding(.bottom, isNotch ? 10 : 8)
        .frame(maxWidth: .infinity)
    }

    private var lyricArea: some View {
        let lyricHeight = IslandVisualGeometry.expandedLyricHeight(
            presentation: presentationStyle,
            showAdjacentLines: appearance.showAdjacentLines,
            hasTranslation: hasTranslationSpace,
            fontSize: appearance.fontSize
        )
        let hasActions = !recoveryActions.isEmpty
        return VStack(spacing: 10) {
            lyricBlock
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: hasActions && primaryText == nil ? 0 : lyricHeight)
            if hasActions {
                recoveryBar
            }
        }
        .frame(height: lyricHeight + (hasActions ? IslandVisualGeometry.recoveryActionsHeight : 0))
        .clipped()
    }

    private func expandedPrimaryLyric(_ text: String) -> some View {
        let fontSize = CGFloat(appearance.fontSize * 1.08)
        let lineLimit = IslandVisualGeometry.expandedPrimaryLyricLineLimit(for: presentationStyle)
        let cardWidth = isNotch ? openedWidth : floatingWidth - 2 * Self.floatingCardInset
        let layout = isExpanded ? expandedLyricLayout.metrics(
            for: text, fontSize: fontSize, width: cardWidth - 2 * expandedContentInset, lineLimit: lineLimit
        ) : nil
        return primaryLyric(text)
            .font(.system(size: layout?.fontSize ?? fontSize, weight: .semibold))
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .frame(maxWidth: layout?.width ?? .infinity)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var lyricBlock: some View {
        if isLoadingLyrics || isImportingLyrics {
            VStack(spacing: 9) {
                Capsule()
                    .fill(OverlayPalette.control)
                    .frame(width: 116, height: 5)
                    .accessibilityHidden(true)
                Text(L10n.t(isImportingLyrics ? "lrc_import.reading" : "status.loading_lyrics"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OverlayPalette.secondary)
            }
            .frame(maxWidth: .infinity)
        } else if let primaryText {
            VStack(spacing: 6) {
                if appearance.showAdjacentLines {
                    adjacentLineView(text: adjacentText(offset: -1), identitySuffix: "prev")
                }

                ZStack {
                    expandedPrimaryLyric(primaryText)
                        .id(primaryLineIdentity)
                        .transition(lyricTransition)
                }
                .frame(
                    minHeight: IslandVisualGeometry.expandedPrimaryLyricHeight(
                        presentation: presentationStyle, fontSize: appearance.fontSize
                    ),
                    alignment: hasTranslationSpace ? .bottom : .center
                )
                .animation(lyricFade, value: primaryLineIdentity)

                if hasTranslationSpace {
                    let translationFont = max(11, appearance.fontSize * 0.72)
                    ZStack {
                        if let translationText, !translationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(translationText)
                                .font(.system(size: translationFont))
                                .foregroundStyle(OverlayPalette.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity)
                                .id(translationText)
                                .transition(lyricTransition)
                        }
                    }
                    .frame(height: ceil(translationFont * 1.4) * 2, alignment: .top)
                    .animation(lyricFade, value: translationText)
                }

                if appearance.showAdjacentLines {
                    adjacentLineView(text: adjacentText(offset: 1), identitySuffix: "next")
                }
            }
            .frame(maxWidth: .infinity)
        } else if isInstrumentalGap {
            // Calm interlude state — avoid a huge empty panel during 間奏.
            instrumentalGapBlock
        } else if let status = statusMessage ?? (recoveryActions.isEmpty ? nil : L10n.t("status.not_found")) {
            Text(status)
                .font(.system(size: max(12, appearance.fontSize * 0.88), weight: .medium))
                .lineLimit(2)
                .foregroundStyle(OverlayPalette.ink.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        } else {
            Text("…")
                .font(.system(size: max(12, appearance.fontSize * 0.88), weight: .medium))
                .foregroundStyle(OverlayPalette.ink.opacity(0.45))
                .frame(maxWidth: .infinity)
        }
    }

    /// Soft placeholder when LRC has no words at the current time (intro / 間奏 / outro).
    private var recoveryBar: some View {
        HStack(spacing: 8) {
            if lyricsAvailability == .plain {
                Text(L10n.t("status.unsynced"))
                    .foregroundStyle(OverlayPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            ForEach(Array(recoveryActions.enumerated()), id: \.element) { index, action in
                let title = recoveryTitle(action)
                Button {
                    onRecoverLyrics?(action)
                } label: {
                    Text(title)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 30)
                        .foregroundStyle(index == 0 && !isImportingLyrics ? OverlayPalette.camera : OverlayPalette.ink)
                        .background(index == 0 && !isImportingLyrics ? appearance.theme.accent : OverlayPalette.control, in: Capsule())
                        .frame(height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OverlayButtonStyle())
                .help(action == .importLRC && isImportingLyrics ? L10n.t("lrc_import.reading") : title)
                .disabled(onRecoverLyrics == nil || isImportingLyrics)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .frame(height: 34)
    }

    private func recoveryTitle(_ action: LyricsRecoveryAction) -> String {
        switch action {
        case .search: L10n.t("menu.search_lyrics")
        case .retry: L10n.t("lyrics.guide.retry")
        case .importLRC: L10n.t("button.import_lrc")
        case .tapSync: L10n.t("button.tap_sync")
        }
    }

    private var instrumentalGapBlock: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: max(22, appearance.fontSize * 1.35), weight: .semibold))
                .foregroundStyle(OverlayPalette.muted)
                .accessibilityHidden(true)

            Text(L10n.t("lyrics.interlude"))
                .font(.system(size: max(15, appearance.fontSize * 0.95), weight: .semibold))
                .foregroundStyle(OverlayPalette.muted)

            if let next = upcomingNonEmptyLine {
                Text(
                    L10n.t(
                        "lyrics.next_line_countdown",
                        formatCountdown(next.secondsUntil(startingAt: position)),
                        next.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                )
                    .font(.system(size: max(12, appearance.fontSize * 0.72), weight: .regular))
                    .foregroundStyle(OverlayPalette.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: appearance.showAdjacentLines ? 88 : 56)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: upcomingNonEmptyLine?.id)
    }

    private var transportBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                transportButton(systemName: "backward.fill", label: L10n.t("overlay.previous")) {
                    onPrevious?()
                }
                transportButton(
                    systemName: track.isPlaying ? "pause.fill" : "play.fill",
                    label: L10n.t(track.isPlaying ? "overlay.pause" : "overlay.play"),
                    emphasized: true
                ) { onPlayPause?() }
                transportButton(systemName: "forward.fill", label: L10n.t("overlay.next")) {
                    onNext?()
                }
            }

            Spacer(minLength: 8)

            if let syncStatusText, !syncStatusText.isEmpty {
                Text(syncStatusText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(OverlayPalette.ink.opacity(0.6))
                    .lineLimit(1)
            }

            Button {
                onToggleTimingControls?()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                    Text(L10n.t("overlay.timing_controls"))
                    Image(systemName: appearance.showTimingControls ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OverlayPalette.ink.opacity(appearance.showTimingControls ? 0.95 : 0.7))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Capsule().fill(OverlayPalette.ink.opacity(appearance.showTimingControls ? 0.16 : 0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(OverlayButtonStyle())
            .help(L10n.t("overlay.timing_controls_help"))
        }
        .frame(maxWidth: .infinity)
    }

    private var timingControls: some View {
        HStack(spacing: 10) {
            Button(L10n.t("button.offset_minus")) { onNudgeTrackOffset?(-0.5) }
                .disabled(trackOffsetSeconds <= -6)
            Button(L10n.t("button.offset_plus")) { onNudgeTrackOffset?(0.5) }
                .disabled(trackOffsetSeconds >= 6)
            Spacer(minLength: 4)
            Text(LyricTimingFormatter.description(seconds: trackOffsetSeconds))
                .monospacedDigit()
                .foregroundStyle(OverlayPalette.ink.opacity(0.7))
                .lineLimit(1)
            Button {
                onResetTrackOffset?()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!hasTrackOffset)
            .help(L10n.t("help.island_offset_reset"))
            .accessibilityLabel(L10n.t("help.island_offset_reset"))
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(OverlayPalette.ink.opacity(0.9))
        .buttonStyle(OverlayButtonStyle())
        .disabled(isLoadingLyrics || isImportingLyrics || lines.isEmpty
            || (lyricsAvailability != .synced && lyricsAvailability != .plain))
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10).fill(OverlayPalette.ink.opacity(0.08)))
    }

    /// Interactive seek bar (drag or click) with time anchors on both ends.
    private var progressScrubber: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fraction = displayFraction
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(OverlayPalette.ink.opacity(0.12))
                        .frame(height: 4)
                    Capsule()
                        .fill(OverlayPalette.secondary.opacity(isScrubbing ? 0.9 : 0.55))
                        .frame(width: max(4, width * fraction), height: 4)
                    Circle()
                        .fill(appearance.theme.accent)
                        .frame(width: isScrubbing ? 10 : 8, height: isScrubbing ? 10 : 8)
                        .offset(x: max(0, width * fraction - (isScrubbing ? 5 : 4)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard canSeek else { return }
                            isScrubbing = true
                            let f = min(1, max(0, value.location.x / width))
                            scrubFraction = f
                        }
                        .onEnded { value in
                            guard canSeek, let duration = track.duration else {
                                isScrubbing = false
                                scrubFraction = nil
                                return
                            }
                            let f = min(1, max(0, value.location.x / width))
                            let seconds = duration * f
                            scrubFraction = f
                            onSeek?(seconds)
                            isScrubbing = false
                            // Let the next player poll provide the authoritative position.
                            scrubFraction = nil
                        }
                )
            }
            .frame(height: 14)

            HStack {
                Text(formatTime(displayPosition))
                Spacer(minLength: 8)
                Text(formatTime(track.duration))
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(OverlayPalette.muted)
        }
        .focusable(canSeek)
        .onMoveCommand { direction in
            switch direction {
            case .left: adjustPlayback(by: -5)
            case .right: adjustPlayback(by: 5)
            default: break
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.t("overlay.progress"))
        .accessibilityValue(progressLabel)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjustPlayback(by: 5)
            case .decrement: adjustPlayback(by: -5)
            @unknown default: break
            }
        }
    }

    private var canSeek: Bool {
        onSeek != nil && (track.duration ?? 0) > 0
    }

    private func adjustPlayback(by seconds: TimeInterval) {
        guard let duration = track.duration, duration > 0 else { return }
        onSeek?(min(duration, max(0, displayPosition + seconds)))
    }

    private var displayFraction: Double {
        if let scrubFraction { return scrubFraction }
        guard let duration = track.duration, duration > 0 else { return 0 }
        return min(1, max(0, playbackPosition / duration))
    }

    private var displayPosition: TimeInterval {
        if let scrubFraction, let duration = track.duration {
            return duration * scrubFraction
        }
        return playbackPosition
    }

    var playbackPosition: TimeInterval {
        track.position ?? position
    }

    private func transportButton(
        systemName: String,
        label: String,
        emphasized: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: emphasized ? 14 : 12, weight: .semibold))
                .foregroundStyle(OverlayPalette.ink.opacity(emphasized ? 0.95 : 0.72))
                .frame(width: emphasized ? 34 : 30, height: emphasized ? 34 : 30)
                .background(Circle().fill(OverlayPalette.ink.opacity(emphasized ? 0.14 : 0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(OverlayButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    private var progressLabel: String {
        "\(formatTime(displayPosition)) / \(formatTime(track.duration))"
    }

    /// Plain lyrics may carry an estimated timeline for display, but their
    /// availability must remain `.plain` so the UI never claims they are synced.
    static func supportsTimelineDisplay(_ availability: LyricsAvailability) -> Bool {
        availability == .synced || availability == .plain
    }

    private var activeIndex: Int? {
        guard Self.supportsTimelineDisplay(lyricsAvailability), !lines.isEmpty else { return nil }
        return LyricLine.activeIndex(in: lines, at: position)
    }

    private var primaryText: String? {
        if let index = activeIndex, lines.indices.contains(index) {
            let text = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// Stable identity for line transitions (index + text so repeats still animate).
    private var primaryLineIdentity: String {
        if let index = activeIndex, let primaryText {
            return "\(index)|\(primaryText)"
        }
        return primaryText ?? ""
    }

    @ViewBuilder
    private func adjacentLineView(text: String?, identitySuffix: String) -> some View {
        let display = text ?? " "
        ZStack {
            Text(display)
                .font(.system(size: appearance.fontSize * 0.68, weight: .regular))
                .foregroundStyle(OverlayPalette.muted.opacity(text == nil ? 0 : 1))
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .id("\(identitySuffix)|\(display)")
                .transition(lyricTransition)
        }
        // Reserve a line so layout doesn’t jump when prev/next is missing.
        .frame(height: appearance.fontSize * 0.9)
        .animation(lyricFade, value: display)
    }

    /// True when we have a timed lyric track but nothing to sing right now
    /// (empty LRC beat, intro, mid-song 間奏, outro before end).
    private var isInstrumentalGap: Bool {
        guard track.isPlaying else { return false }
        guard lyricsAvailability == .synced || lyricsAvailability == .plain else { return false }
        guard !lines.isEmpty else { return false }
        return primaryText == nil
    }

    /// Next non-empty lyric after the playhead (for interlude preview/countdown).
    private var upcomingNonEmptyLine: LyricLine? {
        LyricLine.nextNonEmpty(in: lines, after: position)
    }

    private var upcomingCountdownText: String? {
        guard let line = upcomingNonEmptyLine else { return nil }
        return formatCountdown(line.secondsUntil(startingAt: position))
    }

    private func adjacentText(offset: Int) -> String? {
        guard let index = activeIndex, offset != 0 else { return nil }
        let step = offset > 0 ? 1 : -1
        var i = index + step
        // Walk past empty LRC beats (common during 間奏).
        while lines.indices.contains(i) {
            let text = lines[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
            i += step
        }
        return nil
    }

    private func formatTime(_ seconds: TimeInterval?) -> String {
        PlaybackTimeFormatter.minutesSeconds(seconds)
    }

    private func formatCountdown(_ seconds: Int) -> String {
        let safe = max(0, seconds)
        return String(format: "%02d:%02d", safe / 60, safe % 60)
    }
}
#endif
