import AppKit
import LyrinotchCore
import SwiftUI

/// The window and its settings preview use the same snapshot of each screen.
struct FloatingLyricsDisplay {
    let id: String
    let visibleFrame: CGRect
    var scale: CGFloat = 1

    @MainActor static var connected: [Self] {
        NSScreen.screens.map {
            Self(id: $0.lyrinotchThemeID, visibleFrame: $0.visibleFrame, scale: $0.backingScaleFactor)
        }
    }

    /// Round once to backing pixels so subsequent lyric updates don't fight
    /// AppKit's window alignment, especially after switching display scales.
    func frame(size: CGSize, anchor: FloatingLyricsWindowPosition.Anchor) -> CGRect {
        let width = min(size.width, visibleFrame.width)
        let height = min(size.height, visibleFrame.height)
        func offset(_ fraction: CGFloat, travel: CGFloat) -> CGFloat {
            min(travel, max(0, (fraction * travel * scale).rounded() / scale))
        }
        return CGRect(
            x: visibleFrame.minX + offset(anchor.relativeX, travel: visibleFrame.width - width),
            y: visibleFrame.minY + offset(anchor.relativeY, travel: visibleFrame.height - height),
            width: width, height: height
        )
    }

    func position(of frame: CGRect) -> FloatingLyricsWindowPosition {
        func fraction(_ distance: CGFloat, travel: CGFloat) -> Double {
            travel > 0 ? min(1, max(0, distance / travel)) : 0.5
        }
        return FloatingLyricsWindowPosition(
            x: frame.minX, y: frame.minY,
            anchor: .init(
                displayID: id,
                relativeX: fraction(frame.minX - visibleFrame.minX, travel: visibleFrame.width - frame.width),
                relativeY: fraction(frame.minY - visibleFrame.minY, travel: visibleFrame.height - frame.height)
            )
        )
    }
}

struct FloatingLyricsWindowLayout {
    static let minimumWidth: CGFloat = 240
    static let maximumSize = CGSize(width: 1_000, height: 420)
    static let handleSize: CGFloat = 28
    let display: FloatingLyricsDisplay
    let frame: CGRect

    static func resizedFrame(
        from initial: CGRect,
        delta: CGPoint,
        minimumSize: CGSize,
        visibleFrame: CGRect?
    ) -> CGRect {
        let availableWidth = visibleFrame.map { max(1, $0.maxX - initial.minX) } ?? maximumSize.width
        let availableHeight = visibleFrame.map { max(1, initial.maxY - $0.minY) } ?? maximumSize.height
        let width = min(availableWidth, maximumSize.width, max(minimumSize.width, initial.width + delta.x))
        let height = min(availableHeight, maximumSize.height, max(minimumSize.height, initial.height - delta.y))
        return CGRect(x: initial.minX, y: initial.maxY - height, width: width, height: height)
    }

    /// The first display is primary. Only an explicit drag or resize saves a
    /// new position, so temporarily unplugging a display never loses its anchor.
    init?(
        size: CGSize,
        savedPosition: FloatingLyricsWindowPosition?,
        displays: [FloatingLyricsDisplay]
    ) {
        guard let primary = displays.first else { return nil }
        if let anchor = savedPosition?.anchor, !anchor.displayID.isEmpty,
           anchor.relativeX.isFinite, anchor.relativeY.isFinite {
            if let target = displays.first(where: { $0.id == anchor.displayID }) {
                display = target
                frame = target.frame(size: size, anchor: anchor)
                return
            }
        } else if let savedPosition, savedPosition.x.isFinite, savedPosition.y.isFinite {
            // Legacy coordinates and the end of a manual drag use the screen
            // with the largest overlap, even if AppKit hasn't updated panel.screen.
            let preferred = CGRect(
                origin: CGPoint(x: savedPosition.x, y: savedPosition.y), size: size
            )
            func overlap(_ display: FloatingLyricsDisplay) -> CGFloat {
                let intersection = preferred.intersection(display.visibleFrame)
                return intersection.isNull ? 0 : intersection.width * intersection.height
            }
            if let target = displays.max(by: { overlap($0) < overlap($1) }), overlap(target) > 0 {
                display = target
                let screen = target.visibleFrame
                let width = min(size.width, screen.width)
                let height = min(size.height, screen.height)
                frame = CGRect(
                    x: min(max(preferred.minX, screen.minX), screen.maxX - width),
                    y: min(max(preferred.minY, screen.minY), screen.maxY - height),
                    width: width, height: height
                )
                return
            }
        }

        display = primary
        let screen = primary.visibleFrame
        let width = min(size.width, screen.width)
        let height = min(size.height, screen.height)
        frame = CGRect(
            x: screen.midX - width / 2,
            y: min(screen.minY + 72, screen.maxY - height),
            width: width, height: height
        )
    }
}

extension FloatingLyricsFont {
    var design: Font.Design {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        }
    }
}

extension FloatingLyricsColor {
    var ink: Color {
        switch self {
        case .original: OverlayPalette.ink
        case .warm: Color(red: 1.00, green: 0.83, blue: 0.60)
        case .mint: Color(red: 0.66, green: 0.95, blue: 0.82)
        case .sky: Color(red: 0.67, green: 0.85, blue: 1.00)
        }
    }
}

struct FloatingLyricsContent: Equatable {
    var text: String
    var translation: String?
    let fontSize: Double
    let reservesTranslationSpace: Bool
    let dragHint: String
    var backgroundOpacity: Double
    var shadow: Double = AppPreferences.defaultFloatingLyricsShadow
    var font: FloatingLyricsFont = .system
    var color: FloatingLyricsColor = .original
    var isLocked = false
    var theme: LyricsTheme = .classic
    var highlightedPrefix: String?

    var lyricInk: Color { color == .original ? theme.foreground : color.ink }
    var hasBackground: Bool { backgroundOpacity > 0 }

    var lyricFontSize: Double { AppPreferences.clampedFloatingLyricsFontSize(fontSize) }
    var translationFontSize: Double { lyricFontSize * 0.72 }
    var lyricLineHeight: CGFloat { ceil(lyricFontSize * 1.25) }
    var translationLineHeight: CGFloat { ceil(translationFontSize * 1.25) }
    private var chromeHeight: CGFloat { reservesTranslationSpace ? 31 : 27 }

    var minimumSize: CGSize {
        let translation = reservesTranslationSpace ? translationLineHeight : 0
        return CGSize(width: FloatingLyricsWindowLayout.minimumWidth, height: lyricLineHeight + translation + chromeHeight)
    }

    func preferredSize(_ savedSize: FloatingLyricsWindowSize?) -> CGSize {
        if let savedSize, savedSize.width.isFinite, savedSize.height.isFinite {
            let maximum = FloatingLyricsWindowLayout.maximumSize
            return CGSize(
                width: min(maximum.width, max(minimumSize.width, savedSize.width)),
                height: min(maximum.height, max(minimumSize.height, savedSize.height))
            )
        }

        let translation = reservesTranslationSpace ? translationLineHeight * 2 : 0
        return CGSize(width: 440, height: lyricLineHeight * 2 + translation + chromeHeight)
    }

    func lineCounts(height: CGFloat) -> (lyric: Int, translation: Int) {
        let textHeight = max(0, height - chromeHeight)
        let translatedRows = reservesTranslationSpace
            ? max(1, min(3, Int(textHeight / (lyricLineHeight + translationLineHeight))))
            : 0
        let originalRows = max(1, min(5, Int((textHeight - CGFloat(translatedRows) * translationLineHeight) / lyricLineHeight)))
        return (originalRows, translatedRows)
    }
}

extension FloatingLyricsContent {
    init(
        text: String, translation: String?, preferences: AppPreferences,
        previewTranslation: Bool? = nil, highlightedPrefix: String? = nil
    ) {
        self.init(
            text: text, translation: translation, fontSize: preferences.floatingLyricsFontSize,
            reservesTranslationSpace: previewTranslation ?? preferences.showTranslation,
            dragHint: L10n.t("floating_lyrics.drag_help"),
            backgroundOpacity: preferences.floatingLyricsBackgroundOpacity,
            shadow: preferences.floatingLyricsShadow,
            font: preferences.floatingLyricsFont, color: preferences.floatingLyricsColor,
            isLocked: preferences.floatingLyricsLocked,
            theme: preferences.appearance.theme,
            highlightedPrefix: highlightedPrefix
        )
    }
}

struct FloatingLyricsView: View {
    let content: FloatingLyricsContent
    var showsResizeHandle = true
    @State private var isHovered = false

    private var showsHandles: Bool { isHovered && !content.isLocked }

    var body: some View {
        GeometryReader { geometry in
            let rows = content.lineCounts(height: geometry.size.height)
            VStack(spacing: 6) {
                Capsule()
                    .fill(OverlayPalette.muted)
                    .frame(width: 24, height: 3)
                    .opacity(showsHandles ? 1 : 0)
                    .accessibilityHidden(true)

                VStack(spacing: 4) {
                    content.theme.lyric(content.text, highlightedPrefix: content.highlightedPrefix, ink: content.lyricInk)
                        .font(.system(size: content.lyricFontSize, weight: .semibold, design: content.font.design))
                        .lineLimit(rows.lyric)
                        .frame(
                            height: content.lyricLineHeight * CGFloat(rows.lyric),
                            alignment: content.reservesTranslationSpace ? .bottom : .center
                        )

                    if content.reservesTranslationSpace {
                        Text(content.translation ?? " ")
                            .font(.system(size: content.translationFontSize, design: content.font.design))
                            .foregroundStyle(OverlayPalette.secondary)
                            .lineLimit(rows.translation)
                            .frame(height: content.translationLineHeight * CGFloat(rows.translation), alignment: .top)
                            .accessibilityHidden(content.translation == nil)
                    }
                }
                .multilineTextAlignment(.center)
                .shadow(color: OverlayPalette.camera.opacity(content.shadow), radius: 2, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(content.theme.desktopBackground.opacity(content.backgroundOpacity), in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            if content.hasBackground {
                RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(OverlayPalette.rule, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsResizeHandle && showsHandles {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(OverlayPalette.muted)
                    .frame(width: FloatingLyricsWindowLayout.handleSize, height: FloatingLyricsWindowLayout.handleSize)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .allowsHitTesting(!content.isLocked)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(content.isLocked ? "" : content.dragHint))
    }
}

@MainActor
final class FloatingLyricsWindowController {
    private var panel: FloatingLyricsPanel?
    private var hostingView: FloatingLyricsHostingView?
    private var windowSize = CGSize.zero
    var onGeometryChange: ((FloatingLyricsWindowPosition, FloatingLyricsWindowSize?) -> Void)?

    /// Returns whether the independent window is on screen, so the common
    /// lyric scheduler can run even with the top overlay disabled.
    func update(
        savedPosition: FloatingLyricsWindowPosition?,
        savedSize: FloatingLyricsWindowSize?,
        hideInFullscreen: Bool,
        content: FloatingLyricsContent,
        screenThemes: [String: LyricsTheme] = [:]
    ) -> Bool {
        windowSize = content.preferredSize(savedSize)
        if panel == nil {
            guard let frame = resolvedFrame(savedPosition) else { return false }
            createPanel(frame: frame, content: content)
        }
        guard let panel else { return false }
        panel.setLocked(content.isLocked)
        panel.minimumLyricsSize = content.minimumSize
        if !panel.isDragging {
            guard let frame = resolvedFrame(savedPosition) else {
                hide()
                return false
            }
            if frame != panel.frame {
                panel.setFrame(frame, display: true)
            }
        }
        if !panel.isDragging, hideInFullscreen, panel.screen?.lyrinotchLooksFullscreenOccupied == true {
            hide()
            return false
        }
        // The independent desktop panel can be on a different display from the island.
        var content = content
        if let screen = panel.screen {
            content.theme = screen.lyricsTheme(in: screenThemes, fallback: content.theme)
        }
        let displayedContent = hostingView?.rootView.content
        if displayedContent != content {
            let backgroundChanged = displayedContent?.backgroundOpacity != content.backgroundOpacity
            panel.title = L10n.t("floating_lyrics.section")
            hostingView?.rootView = FloatingLyricsView(content: content)
            if backgroundChanged {
                panel.hasShadow = content.hasBackground
                panel.invalidateShadow()
            }
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        return true
    }

    func hide() {
        panel?.cancelDrag()
        if panel?.isVisible == true { panel?.orderOut(nil) }
        guard let hostingView else { return }
        var content = hostingView.rootView.content
        guard !content.text.isEmpty || content.translation != nil || content.highlightedPrefix != nil else { return }
        content.text = ""
        content.translation = nil
        content.highlightedPrefix = nil
        hostingView.rootView = FloatingLyricsView(content: content)
    }

    func shutdown() {
        panel?.orderOut(nil)
        panel = nil
        hostingView = nil
    }

    private func resolvedFrame(_ position: FloatingLyricsWindowPosition?) -> CGRect? {
        FloatingLyricsWindowLayout(
            size: windowSize, savedPosition: position, displays: FloatingLyricsDisplay.connected
        )?.frame
    }

    private func createPanel(frame: CGRect, content: FloatingLyricsContent) {
        let panel = FloatingLyricsPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.title = L10n.t("floating_lyrics.section")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = content.hasBackground
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = FloatingLyricsHostingView(rootView: FloatingLyricsView(content: content))
        host.safeAreaRegions = []
        panel.contentView = host
        panel.onDragEnd = { [weak self, weak panel] resized in
            guard let self, let panel else { return }
            guard let layout = FloatingLyricsWindowLayout(
                size: resized ? panel.frame.size : self.windowSize,
                savedPosition: .init(x: panel.frame.minX, y: panel.frame.minY),
                displays: FloatingLyricsDisplay.connected
            ) else { return }
            if layout.frame != panel.frame { panel.setFrame(layout.frame, display: true) }
            let position = layout.display.position(of: layout.frame)
            let size = resized ? FloatingLyricsWindowSize(width: layout.frame.width, height: layout.frame.height) : nil
            self.onGeometryChange?(position, size)
        }
        self.panel = panel
        self.hostingView = host
    }
}

private final class FloatingLyricsPanel: NSPanel {
    private struct Drag {
        let mouse: CGPoint
        let frame: CGRect
        let visibleFrame: CGRect?
        let resizing: Bool
    }

    var onDragEnd: ((Bool) -> Void)?
    var minimumLyricsSize = CGSize(width: FloatingLyricsWindowLayout.minimumWidth, height: 55)
    private var drag: Drag?
    var isDragging: Bool { drag != nil }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func cancelDrag() {
        drag = nil
    }

    func setLocked(_ locked: Bool) {
        guard ignoresMouseEvents != locked else { return }
        cancelDrag()
        ignoresMouseEvents = locked
        if let contentView { invalidateCursorRects(for: contentView) }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            guard !ignoresMouseEvents else { return }
            let handle = FloatingLyricsWindowLayout.handleSize
            let resizeRect = CGRect(x: frame.width - handle, y: 0, width: handle, height: handle)
            drag = Drag(
                mouse: NSEvent.mouseLocation, frame: frame,
                visibleFrame: screen?.visibleFrame, resizing: resizeRect.contains(event.locationInWindow)
            )
        case .leftMouseDragged:
            guard let drag else { return }
            let mouse = NSEvent.mouseLocation
            let delta = CGPoint(x: mouse.x - drag.mouse.x, y: mouse.y - drag.mouse.y)
            if drag.resizing {
                setFrame(FloatingLyricsWindowLayout.resizedFrame(
                    from: drag.frame, delta: delta,
                    minimumSize: minimumLyricsSize, visibleFrame: drag.visibleFrame
                ), display: true)
            } else {
                setFrameOrigin(CGPoint(x: drag.frame.minX + delta.x, y: drag.frame.minY + delta.y))
            }
        case .leftMouseUp:
            guard let drag else { return }
            self.drag = nil
            if frame != drag.frame { onDragEnd?(drag.resizing) }
        default:
            super.sendEvent(event)
        }
    }
}

private final class FloatingLyricsHostingView: NSHostingView<FloatingLyricsView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard window?.ignoresMouseEvents != true else { return }
        addCursorRect(bounds, cursor: .openHand)
        let handle = FloatingLyricsWindowLayout.handleSize
        let corner = CGRect(
            x: bounds.maxX - handle, y: isFlipped ? bounds.maxY - handle : bounds.minY,
            width: handle, height: handle
        )
        addCursorRect(corner, cursor: .crosshair)
    }
}
