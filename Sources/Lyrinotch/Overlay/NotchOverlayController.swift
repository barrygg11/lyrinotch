import AppKit
import SwiftUI
import LyrinotchCore

/// Top overlay panel:
/// - **notchIsland**: welded to camera housing (vibe-notch style)
/// - **floatingHUD**: free-floating card below the menu bar on non-notch displays
@MainActor
final class NotchOverlayController {
    private var panel: NotchPanel?
    private var renderer: NotchOverlayRenderer?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?

    private var moveMonitor: MouseEventMonitor?
    private var clickMonitor: MouseEventMonitor?
    private var hoverTask: Task<Void, Never>?
    private var hoverState = OverlayHoverState()
    /// Display that currently owns the panel frame. `panel.screen` can lag while
    /// the cursor has already crossed to another display, so keep the selector's
    /// resolved display identity explicitly.
    private var positionedScreenID: CGDirectDisplayID?

    private(set) var isVisible = false
    private(set) var presentationStyle: OverlayPresentationStyle = .notchIsland

    private var latestTrack = Track.empty
    private var latestLines: [LyricLine] = []
    private var latestPosition: TimeInterval = 0
    private var collapsedLyricText: String?
    private var collapsedLyricHeightCache: (text: String, device: CGSize, extra: CGFloat, font: Double, height: CGFloat)?
    private var latestAvailability: LyricsAvailability = .skipped
    private var latestStatus: String?
    private var latestSource: MusicPlayerSource?
    private var latestArtwork: NSImage?
    private var islandMode: IslandMode = .collapsed
    private var expandLocked = false
    private var appearance = OverlayAppearance.default
    private var screenThemes: [String: LyricsTheme] = [:]
    private var screenPlacement: ScreenPlacement = .preferNotched
    private var verticalOffset: CGFloat = 0
    private var islandExtraWidth: CGFloat = 0
    private var lyricAccent: Color?
    private var translationText: String?
    private var reservesTranslationSpace = false
    private var recoveryActions: [LyricsRecoveryAction] = []
    private var isImportingLyrics = false
    private var isLoadingLyrics = false
    private var syncStatusText: String?
    private var trackOffsetSeconds: Double = 0
    private var hasTrackOffset = false

    var onToggleExpand: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onPlayPause: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((TimeInterval) -> Void)?
    var onRefreshLyrics: (() -> Void)?
    var onRecoverLyrics: ((LyricsRecoveryAction) -> Void)?
    var onNudgeTrackOffset: ((Double) -> Void)?
    var onResetTrackOffset: (() -> Void)?
    var onToggleTimingControls: (() -> Void)?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.resetHoverInteraction()
                self.refreshPresentationStyle()
                self.reposition()
                self.render()
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.resetHoverInteraction()
                self.reposition()
                if self.isVisible {
                    self.panel?.orderFrontRegardless()
                }
            }
        }
    }

    func shutdown() {
        onHoverChanged = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        spaceObserver = nil
        stopMonitors()
        setVisible(false)
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else {
            if visible { refreshMouseEventPassthrough() }
            return
        }
        isVisible = visible
        if visible {
            ensurePanel()
            refreshPresentationStyle()
            render()
            reposition()
            applyMousePolicy()
            startMonitors()
            panel?.orderFrontRegardless()
        } else {
            stopMonitors()
            // Pause the independent equalizer animations as well as the
            // AppModel display timer while the existing window is ordered out.
            if renderer != nil { render() }
            panel?.orderOut(nil)
        }
    }

    func apply(
        appearance: OverlayAppearance,
        screenPlacement: ScreenPlacement,
        verticalOffset: Double,
        islandExtraWidth: Double = 0,
        hoverMode: OverlayHoverMode = .dwell,
        screenThemes: [String: LyricsTheme] = [:]
    ) {
        let interactionChanged = self.screenPlacement != screenPlacement || hoverState.mode != hoverMode
        self.appearance = appearance
        self.screenThemes = screenThemes
        self.screenPlacement = screenPlacement
        self.verticalOffset = CGFloat(verticalOffset)
        self.islandExtraWidth = CGFloat(max(0, islandExtraWidth))
        if interactionChanged {
            resetHoverInteraction(mode: hoverMode)
        }
        refreshPresentationStyle()
        applyMousePolicy()
        if isVisible {
            render()
        }
        if isVisible { reposition() }
    }

    func update(
        track: Track,
        lines: [LyricLine],
        position: TimeInterval,
        lyricsAvailability: LyricsAvailability,
        statusMessage: String?,
        islandMode: IslandMode,
        expandLocked: Bool = false,
        playerSource: MusicPlayerSource? = nil,
        artwork: NSImage? = nil,
        lyricAccent: Color? = nil,
        translationText: String? = nil,
        isLoadingLyrics: Bool = false,
        syncStatusText: String? = nil,
        trackOffsetSeconds: Double = 0,
        hasTrackOffset: Bool = false,
        reservesTranslationSpace: Bool = false,
        recoveryActions: [LyricsRecoveryAction] = [],
        isImportingLyrics: Bool = false
    ) {
        let layoutChanged = self.islandMode != islandMode || self.expandLocked != expandLocked
        let hadTranslationSpace = hasTranslationSpace
        let hadRecoveryActions = !self.recoveryActions.isEmpty
        latestTrack = track
        latestLines = lines
        latestPosition = position
        if islandMode == .collapsed, !isLoadingLyrics, !isImportingLyrics,
           lyricsAvailability == .synced || lyricsAvailability == .plain,
           let index = LyricLine.activeIndex(in: lines, at: position) {
            collapsedLyricText = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            collapsedLyricText = nil
            collapsedLyricHeightCache = nil
        }
        latestAvailability = lyricsAvailability
        latestStatus = statusMessage
        latestSource = playerSource
        latestArtwork = artwork
        self.lyricAccent = lyricAccent
        self.translationText = translationText
        self.reservesTranslationSpace = reservesTranslationSpace
        self.recoveryActions = recoveryActions
        self.isImportingLyrics = isImportingLyrics
        self.isLoadingLyrics = isLoadingLyrics
        self.syncStatusText = syncStatusText
        self.trackOffsetSeconds = trackOffsetSeconds
        self.hasTrackOffset = hasTrackOffset
        self.islandMode = islandMode
        self.expandLocked = expandLocked
        if layoutChanged {
            applyMousePolicy()
        }
        if isVisible {
            if hadTranslationSpace != hasTranslationSpace || hadRecoveryActions != !recoveryActions.isEmpty {
                reposition()
                refreshMouseEventPassthrough()
            }
            render()
        }
    }

    // MARK: - Presentation style

    private func refreshPresentationStyle() {
        let screen = currentScreen()
        let hasNotch = screen.map { NotchGeometry.isNotchedDisplay($0) } ?? false
        presentationStyle = hasNotch ? .notchIsland : .floatingHUD
        // Floating HUD sits lower; notch mode rides above menu bar.
        if presentationStyle == .notchIsland {
            panel?.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        } else {
            panel?.level = .floating
        }
    }

    // MARK: - Mouse policy

    private func applyMousePolicy() {
        refreshMouseEventPassthrough()
    }

    /// The panel canvas is always expanded-sized. When
    /// `ignoresMouseEvents == false`, that whole rectangle steals clicks from apps
    /// below — disastrous with 「維持展開」. Only accept mouse while the cursor is
    /// actually over the *visual* island; empty canvas always passes through.
    private func refreshMouseEventPassthrough() {
        guard let panel else { return }
        guard isVisible else {
            panel.ignoresMouseEvents = true
            return
        }

        // Keep receiving while a button is held (scrub / drag) even if the cursor
        // briefly leaves the hit rect.
        if !panel.ignoresMouseEvents, NSEvent.pressedMouseButtons != 0 {
            return
        }

        guard let screen = currentScreen() else {
            panel.ignoresMouseEvents = true
            return
        }
        let overIsland = interactiveScreenRect(on: screen).contains(NSEvent.mouseLocation)

        switch presentationStyle {
        case .notchIsland:
            // Collapsed: global monitors drive hover/click; panel stays pass-through.
            // Expanded: only the pill is interactive — never the transparent canvas.
            if islandMode == .expanded {
                panel.ignoresMouseEvents = !overIsland
            } else {
                panel.ignoresMouseEvents = true
            }
        case .floatingHUD:
            if islandMode == .expanded {
                panel.ignoresMouseEvents = !overIsland
            } else if appearance.clickThrough {
                panel.ignoresMouseEvents = true
            } else {
                panel.ignoresMouseEvents = !overIsland
            }
        }
    }

    private func startMonitors() {
        stopMonitors()

        // Mouse up must re-evaluate an exit deferred while dragging, even when
        // the pointer remains stationary after releasing outside the island.
        moveMonitor = MouseEventMonitor(mask: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseMove() }
        }
        moveMonitor?.start()

        clickMonitor = MouseEventMonitor(mask: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleMouseDown() }
        }
        clickMonitor?.start()
    }

    private func stopMonitors() {
        resetHoverInteraction()
        moveMonitor?.stop()
        moveMonitor = nil
        clickMonitor?.stop()
        clickMonitor = nil
    }

    private func handleMouseMove() {
        guard isVisible, let screen = currentScreen() else { return }
        if screenPlacement == .mouseCursor,
           positionedScreenID != Self.displayID(for: screen)
        {
            // `.mouseCursor` is dynamic: crossing displays must update both the
            // frame and notch-vs-floating presentation, not only hover hit tests.
            resetHoverInteraction()
            refreshPresentationStyle()
            render()
            reposition()
        }
        // Always recompute pass-through so 「維持展開」 never blocks other apps.
        refreshMouseEventPassthrough()

        let inTarget = interactiveScreenRect(on: screen).contains(NSEvent.mouseLocation)

        // A drag keeps playback controls usable while the pointer crosses the edge.
        if NSEvent.pressedMouseButtons != 0, !inTarget { return }
        guard hoverState.pointerIsInside != inTarget else { return }
        hoverTask?.cancel()
        if let expanded = hoverState.move(inside: inTarget, at: ProcessInfo.processInfo.systemUptime) {
            onHoverChanged?(expanded)
        }
        scheduleHoverTransition()
    }

    private func handleMouseDown() {
        guard isVisible, let screen = currentScreen() else { return }
        let loc = NSEvent.mouseLocation
        let target = interactiveScreenRect(on: screen)

        switch islandMode {
        case .collapsed:
            // Click on notch opens immediately (no dwell).
            if target.contains(loc) {
                hoverTask?.cancel()
                onHoverChanged?(hoverState.click(inside: true))
            }
        case .expanded:
            // Click outside collapses (unless 「維持展開」 is handled in AppModel).
            if !target.contains(loc) {
                hoverTask?.cancel()
                onHoverChanged?(hoverState.click(inside: false))
            }
        }
    }

    func dismissHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hoverState.dismiss()
    }

    private func resetHoverInteraction(mode: OverlayHoverMode? = nil) {
        hoverTask?.cancel()
        hoverTask = nil
        hoverState.reset(mode: mode)
        onHoverChanged?(false)
    }

    private func scheduleHoverTransition() {
        guard let deadline = hoverState.deadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        hoverTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, self.isVisible else { return }
            self.hoverTask = nil
            if let expanded = self.hoverState.consumeTransition(at: ProcessInfo.processInfo.systemUptime) {
                self.onHoverChanged?(expanded)
            }
        }
    }

    /// Hover / click target = **visual island**, not the full transparent panel canvas.
    private func interactiveScreenRect(on screen: NSScreen) -> CGRect {
        let canvas = windowFrame(for: screen)
        let visual = visualIslandSize(on: screen)
        let x = canvas.midX - visual.width / 2
        // AppKit: origin bottom-left; panel top is canvas.maxY.
        let y = canvas.maxY - visual.height
        return CGRect(x: x, y: y, width: visual.width, height: visual.height)
            .insetBy(dx: -10, dy: -8)
    }

    /// Drawn island size for the current mode (hit-testing + hover).
    /// Must match `NotchOverlayView` / `IslandVisualGeometry` so edge controls stay clickable.
    private func visualIslandSize(on screen: NSScreen) -> CGSize {
        IslandVisualGeometry.visualSize(
            presentation: presentationStyle,
            mode: islandMode,
            deviceNotch: screen.lyrinotchSize,
            islandExtraWidth: islandExtraWidth,
            showAdjacentLines: appearance.showAdjacentLines,
            hasTranslation: hasTranslationSpace,
            fontSize: appearance.fontSize,
            showTimingControls: appearance.showTimingControls,
            showsRecoveryActions: !recoveryActions.isEmpty,
            collapsedNotchLyricHeight: collapsedNotchLyricHeight(deviceNotch: screen.lyrinotchSize)
        )
    }

    private func collapsedNotchLyricHeight(deviceNotch: CGSize) -> CGFloat {
        guard presentationStyle == .notchIsland, islandMode == .collapsed,
              let text = collapsedLyricText, !text.isEmpty else {
            return IslandVisualGeometry.collapsedLyricLipHeight
        }
        if let cache = collapsedLyricHeightCache,
           cache.text == text, cache.device == deviceNotch,
           cache.extra == islandExtraWidth, cache.font == appearance.fontSize {
            return cache.height
        }
        let height = IslandVisualGeometry.collapsedNotchLyricLayout(
            text: text, deviceNotch: deviceNotch,
            islandExtraWidth: islandExtraWidth, fontSize: appearance.fontSize
        ).height
        collapsedLyricHeightCache = (text, deviceNotch, islandExtraWidth, appearance.fontSize, height)
        return height
    }

    /// Keep the transparent canvas large enough to expand without resizing the NSPanel.
    private func contentSize(on screen: NSScreen) -> CGSize {
        IslandVisualGeometry.contentSize(
            presentation: presentationStyle,
            deviceNotch: screen.lyrinotchSize,
            islandExtraWidth: islandExtraWidth,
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

    // MARK: - Panel

    private func ensurePanel() {
        if panel != nil { return }

        guard let screen = currentScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = windowFrame(for: screen)

        let panel = NotchPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        let renderer = NotchOverlayRenderer(
            content: makeContent(
                screen: screen,
                deviceNotch: screen.lyrinotchSize,
                hasNotch: screen.hasPhysicalNotch,
                style: presentationStyle
            ),
            callbacks: makeCallbacks()
        )
        let hosting = renderer.hostingView
        if #available(macOS 13.0, *) {
            hosting.safeAreaRegions = []
        }
        // Required for SwiftUI materials (Liquid Glass) to sample desktop behind the panel.
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.hitTestRect = { [weak self] in
            self?.contentHitRectInWindow() ?? .zero
        }
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        panel.ignoresMouseEvents = true

        self.panel = panel
        self.renderer = renderer
        refreshPresentationStyle()
    }

    private func render() {
        ensurePanel()
        let screen = currentScreen() ?? NSScreen.main
        let notch = screen?.lyrinotchSize ?? CGSize(width: 180, height: 32)
        let hasNotch = screen.map { NotchGeometry.isNotchedDisplay($0) } ?? false
        renderer?.update(makeContent(
            screen: screen,
            deviceNotch: notch,
            hasNotch: hasNotch,
            style: presentationStyle
        ))
    }

    private func makeContent(
        screen: NSScreen?,
        deviceNotch: CGSize,
        hasNotch: Bool,
        style: OverlayPresentationStyle
    ) -> NotchOverlayContent {
        var resolved = appearance
        if let screen {
            resolved.theme = screen.lyricsTheme(in: screenThemes, fallback: appearance.theme)
        }
        // A hidden renderer doesn't receive ordinary playback updates. Drop
        // its old snapshot now, then rebuild from the model when shown.
        return NotchOverlayContent(
            isPresentationActive: isVisible,
            track: isVisible ? latestTrack : .empty,
            lines: isVisible ? latestLines : [],
            position: latestPosition,
            lyricsAvailability: latestAvailability,
            appearance: resolved,
            statusMessage: isVisible ? latestStatus : nil,
            islandMode: islandMode,
            deviceNotchSize: deviceNotch,
            hasPhysicalNotch: hasNotch,
            presentationStyle: style,
            expandLocked: expandLocked,
            playerSource: latestSource,
            artwork: isVisible ? latestArtwork : nil,
            lyricAccent: lyricAccent,
            islandExtraWidth: islandExtraWidth,
            translationText: isVisible ? translationText : nil,
            isLoadingLyrics: isLoadingLyrics,
            syncStatusText: syncStatusText,
            trackOffsetSeconds: trackOffsetSeconds,
            hasTrackOffset: hasTrackOffset,
            reservesTranslationSpace: reservesTranslationSpace,
            recoveryActions: recoveryActions,
            isImportingLyrics: isImportingLyrics
        )
    }

    private func makeCallbacks() -> NotchOverlayCallbacks {
        NotchOverlayCallbacks(
            onToggleExpand: { [weak self] in self?.onToggleExpand?() },
            onPlayPause: { [weak self] in self?.onPlayPause?() },
            onNext: { [weak self] in self?.onNext?() },
            onPrevious: { [weak self] in self?.onPrevious?() },
            onSeek: { [weak self] seconds in self?.onSeek?(seconds) },
            onRefreshLyrics: { [weak self] in self?.onRefreshLyrics?() },
            onNudgeTrackOffset: { [weak self] delta in self?.onNudgeTrackOffset?(delta) },
            onResetTrackOffset: { [weak self] in self?.onResetTrackOffset?() },
            onToggleTimingControls: { [weak self] in self?.onToggleTimingControls?() },
            onRecoverLyrics: { [weak self] in self?.onRecoverLyrics?($0) }
        )
    }

    func reposition() {
        guard let panel, let screen = currentScreen() else { return }
        // Canvas is always expanded-sized and top-centered; do not animate frame on mode change.
        let frame = windowFrame(for: screen)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        positionedScreenID = Self.displayID(for: screen)
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    /// Screen frame of the transparent canvas (expanded size), centered on the notch.
    private func windowFrame(for screen: NSScreen) -> NSRect {
        let size = contentSize(on: screen)
        let x = screen.frame.midX - size.width / 2
        switch presentationStyle {
        case .notchIsland:
            let nudge = min(max(verticalOffset, -4), 12) * 0.25
            let y = screen.frame.maxY - size.height - nudge
            return NSRect(x: x, y: y, width: size.width, height: size.height)
        case .floatingHUD:
            let gap: CGFloat = 4 + min(max(verticalOffset, 0), 20)
            let top = screen.visibleFrame.maxY - gap
            return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        }
    }

    private func currentScreen() -> NSScreen? {
        ScreenSelector.screen(for: screenPlacement)
    }

    /// Hit area in **window** coordinates (origin bottom-left) for the **visual island only**.
    /// Empty canvas around the island stays click-through via PassThroughHostingView.
    private func contentHitRectInWindow() -> CGRect {
        guard let panel, let screen = currentScreen() else { return .zero }
        let visual = visualIslandSize(on: screen)
        let pw = panel.frame.width
        let ph = panel.frame.height
        let x = (pw - visual.width) / 2
        let y = ph - visual.height // top-aligned
        return CGRect(x: x, y: y, width: visual.width, height: visual.height)
    }
}
