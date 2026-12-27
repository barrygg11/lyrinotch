import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import LyrinotchCore

/// The player and the edit revision at the moment a file picker opens.
struct LocalLRCSelection: Equatable {
    let identity: TrackIdentity
    let revision: Int
}

/// Coordinates Spotify / Apple Music polling, lyrics, island, prefs, and hotkeys.
@MainActor
@Observable
final class AppModel {
    var nowPlaying = NowPlayingSnapshot.playerNotRunning
    var lyrics = LyricsSnapshot.skipped {
        didSet {
            displays.timelineChanged()
        }
    }
    var preferences = AppPreferences.default
    var lastError: String?
    /// Transient player-query warning kept separate from command/settings errors.
    var playbackWarning: String?
    var launchAtLoginStatusText = L10n.t("login.unknown")
    var hotKeyStatusText = L10n.t("hotkey.default")
    /// True while a lyrics network/Music fetch is in flight.
    var isFetchingLyrics = false
    /// Optional translation of the current primary lyric line.
    var currentTranslation: String? { displays.translation.current }
    let lyricsSearch = LyricsSearchState()
    /// Live status for automatic lyric-offset calibration.
    var offsetCalibrationStatusText: String? { calibration.statusText }
    /// Status for local LRC import and manual timeline operations.
    var lyricsTimelineOperationStatusText: String?
    var isImportingLocalLRC = false
    var tapSyncProject: TapSyncProject?
    var tapSyncSelectedLineIndex: Int?
    var tapSyncStatusText: String?
    private var tapSyncTargetTrackKey: String?
    /// Orders local/import/search timeline mutations that may cross an actor hop.
    private var manualTimelineRequestID = 0
    private var localLRCImportTask: Task<Void, Never>?
    private var manualTimelineMutationQueue: ManualTimelineMutationQueue { lyricsCoordinator.mutations }
    private var postMutationRefresh: Task<Void, Never>?
    /// A reload may be waiting for local writes or for a valid player poll.
    /// Only the latter can be consumed by a normal same-track poll.
    private enum LyricsReload { case idle, afterMutation, ready }
    private var lyricsReload: LyricsReload = .idle
    var currentTrackAutoOffsetSeconds: Double? { calibration.currentOffset?.offsetSeconds }
    /// Live total applied to the lyric playhead (for Settings diagnostics).
    var effectiveLyricOffsetSeconds: Double { effectiveLyricOffset }

    var globalLyricOffsetSeconds: Double { preferences.lyricOffsetSeconds }

    var trackLyricOffsetSeconds: Double { currentTrackAutoOffsetSeconds ?? 0 }

    private var localLRCOpenPanel: NSOpenPanel?
    private var overlayLRCImportError: String?
    @ObservationIgnored var openLyricsTool: ((LyricsRecoveryAction) -> Void)?
    var selectedSettingsTab: SettingsTab = .general
    var appearanceTarget: AppearanceTarget = .notch

    func openAppearanceSettings(for target: AppearanceTarget) {
        appearanceTarget = target
        selectedSettingsTab = .appearance
    }

    var lyricsRecoveryGuidance: LyricsRecoveryGuidance {
        LyricsRecoveryGuidance(
            playerAvailability: nowPlaying.availability,
            isLoading: isFetchingLyrics,
            lyricsAvailability: lyrics.availability,
            canStartTapSync: lyrics.availability == .plain && canStartTapSync
        )
    }

    var canStartTapSync: Bool {
        guard nowPlaying.availability == .ready else { return false }
        if lyrics.availability == .plain, !lyrics.plainLines.isEmpty { return true }
        return lyrics.availability == .synced
            && lyrics.source == TapSyncProject.outputSource
            && tapSyncStore.project(
                for: nowPlaying.track,
                source: nowPlaying.source,
                matching: lyrics
            ) != nil
    }

    var tapSyncPlaybackPosition: TimeInterval {
        playbackClock.position()
    }

    /// A candidate has its own timeline. Never apply the selected lyrics' calibration to it.
    var lyricsSearchPreviewClock: PlaybackClock? {
        guard nowPlaying.availability == .ready, lyricsSearch.canApply(to: trackKey(nowPlaying)) else { return nil }
        return playbackClock
    }

    var tapSyncIsPlaying: Bool {
        nowPlaying.availability == .ready
            && (nowPlaying.track.isPlaying || playbackClock.isPlaying)
    }

    var tapSyncAnchorCount: Int { tapSyncProject?.anchors.count ?? 0 }

    var tapSyncUsableLineCount: Int {
        tapSyncProject?.nonEmptyLineIndices.count ?? 0
    }

    var currentTapSyncCoverageText: String? {
        guard nowPlaying.availability == .ready,
              lyrics.source == TapSyncProject.outputSource,
              let project = tapSyncStore.project(
                for: nowPlaying.track,
                source: nowPlaying.source,
                matching: lyrics
              )
        else { return nil }
        return L10n.t(
            "tap_sync.coverage",
            project.anchors.count,
            project.nonEmptyLineIndices.count
        )
    }

    var tapSyncSelectedLineText: String? {
        guard let project = tapSyncProject,
              let index = tapSyncSelectedLineIndex,
              project.lineTexts.indices.contains(index)
        else { return nil }
        return project.lineTexts[index]
    }

    func tapSyncAnchorTime(for lineIndex: Int) -> TimeInterval? {
        tapSyncProject?.anchors.first(where: { $0.lineIndex == lineIndex })?.playbackTime
    }

    /// Whether Settings should offer the existing manual lyrics picker as the
    /// next action. Automatic calibration requires a real timed timeline; a
    /// provider's plain-text estimate cannot be corrected reliably by the mic.
    var shouldOfferSyncedLyricsSearch: Bool {
        guard nowPlaying.availability == .ready, !isFetchingLyrics else { return false }
        return lyrics.availability != .synced || CalibrationCoordinator.usableTimes(in: lyrics).count < 3
    }

    private let lyricsCoordinator: LyricsCoordinator
    private let playbackCoordinator: PlaybackCoordinator
    private let artworkService = ArtworkService()
    private let legacyResponseCache: URLCache?
    private let localLRCImporter = LocalLRCImporter()
    private let displays: OverlayCoordinator
    private var overlay: NotchOverlayController { displays.overlay }
    private let store: PreferencesStore
    private let calibration: CalibrationCoordinator
    private var tapSyncStore: TapSyncProjectStore { lyricsCoordinator.tapSyncStore }
    private let artworkImageOverride: (@MainActor (Track, MusicPlayerSource?) async -> NSImage?)?
    private let localLRCImportOverride: ((URL) async throws -> LocalLRCImportResult)?
    private let rendersOverlay: Bool

    private var tickRequestID = 0
    private var consecutiveNowPlayingErrors = 0
    var lastTrackKey: String?
    private var artworkImage: NSImage? {
        didSet { artworkAccent = ArtworkColorSampler.lyricAccent(from: artworkImage) }
    }
    private var artworkAccent: Color?
    private var artworkFetchTask: Task<Void, Never>?
    private var artworkRequestID = 0
    private var artworkTrackKey: String?
    private var artworkRetryAfter: Date?
    /// Transient expand after track change or hotkey pulse.
    private var transientExpandUntil: Date?
    private var transientExpandTask: Task<Void, Never>?
    /// Pointer is over the notch island / floating pill (auto expand while true).
    private var isHoveringIsland = false
    /// Local playhead that interpolates while Spotify/Music polls are sparse / blocked.
    private var playbackClock = PlaybackClock()

    var isOverlayVisible: Bool { preferences.isOverlayVisible }
    var appearance: OverlayAppearance { preferences.appearance }
    var appearancePreviewArtwork: NSImage? { artworkImage }
    var appearancePreviewAccent: Color? { artworkAccent }

    var effectiveIslandMode: IslandMode {
        if preferences.preferExpanded { return .expanded }
        // Pointer over the notch / floating pill.
        if isHoveringIsland { return .expanded }
        // Brief expand from hotkey / track change / click.
        if let until = transientExpandUntil, Date() < until { return .expanded }
        return .collapsed
    }

    var islandModeLabel: String {
        L10n.t("menu.display", overlay.presentationStyle.localizedName, effectiveIslandMode.localizedName)
    }

    var islandModeSummary: String {
        L10n.t("status.presentation_value", overlay.presentationStyle.localizedName, effectiveIslandMode.localizedName)
    }

    /// Active UI language (also drives `L10n.current`).
    var preferredLanguage: AppLanguage {
        preferences.preferredLanguage
    }

    init(
        pollIntervalMs: Int = 800,
        playbackEnvironment: PlaybackCoordinator.Environment? = nil,
        playbackService: PlaybackService = PlaybackService(),
        store: PreferencesStore = PreferencesStore(),
        lyricsService: LyricsService = LyricsService(),
        trackOffsetStore: TrackLyricOffsetStore = TrackLyricOffsetStore(),
        tapSyncStore: TapSyncProjectStore = TapSyncProjectStore(),
        legacyResponseCache: URLCache? = nil,
        lyricsSnapshotOverride: ((Track) async -> LyricsSnapshot)? = nil,
        nowPlayingSnapshotOverride: (() async -> NowPlayingSnapshot)? = nil,
        artworkImageOverride: (@MainActor (Track, MusicPlayerSource?) async -> NSImage?)? = nil,
        translate: @escaping @MainActor (String, String) async -> String? = {
            await TranslationService.shared.translate($0, to: $1)
        },
        localLRCImportOverride: ((URL) async throws -> LocalLRCImportResult)? = nil,
        offsetCalibrator: (any LyricOffsetCalibrating)? = nil,
        micCalibrationLikelyUsefulOverride: (() -> Bool)? = nil,
        calibrationEnvironment: @escaping () -> (route: AudioOutputProbe.Route, identity: String?) =
            AudioOutputProbe.defaultMicrophoneEnvironment,
        waitForCalibrationRetry: @escaping @MainActor (TimeInterval) async throws -> Void = {
            try await Task.sleep(for: .seconds($0))
        },
        rendersOverlay: Bool = true
    ) {
        self.playbackCoordinator = PlaybackCoordinator(
            pollIntervalMs: pollIntervalMs, environment: playbackEnvironment,
            transport: playbackService, snapshotOverride: nowPlayingSnapshotOverride
        )
        self.store = store
        self.lyricsCoordinator = LyricsCoordinator(
            service: lyricsService, tapSyncStore: tapSyncStore, lyricsSnapshotOverride: lyricsSnapshotOverride
        )
        self.legacyResponseCache = legacyResponseCache
        self.artworkImageOverride = artworkImageOverride
        self.displays = OverlayCoordinator(translate: translate)
        self.localLRCImportOverride = localLRCImportOverride
        self.calibration = CalibrationCoordinator(
            calibrator: offsetCalibrator ?? LyricOffsetCalibrator(),
            store: trackOffsetStore,
            micLikelyUseful: micCalibrationLikelyUsefulOverride,
            environment: calibrationEnvironment,
            waitForRetry: waitForCalibrationRetry
        )
        self.rendersOverlay = rendersOverlay
        var loadedPreferences = store.load()
        let normalizedSource = loadedPreferences.lyricsSourcePreference.normalizedForSettings
        if normalizedSource != loadedPreferences.lyricsSourcePreference {
            loadedPreferences.lyricsSourcePreference = normalizedSource
            store.save(loadedPreferences)
        }
        self.preferences = loadedPreferences
        L10n.apply(preferences.preferredLanguage)
        calibration.playback = { [weak self] in
            guard let self, self.nowPlaying.availability == .ready,
                  !self.manualTimelineMutationQueue.isTerminating else { return nil }
            return .init(
                track: self.nowPlaying.track,
                lyrics: self.lyrics,
                clock: self.playbackClock,
                automatic: self.preferences.autoCalibrateLyricOffset,
                globalOffset: self.preferences.lyricOffsetSeconds
            )
        }
        calibration.onChange = { [weak self] in self?.pushOverlay() }
        Task {
            await lyricsService.setPreference(preferences.lyricsSourcePreference)
        }
        if rendersOverlay {
            displays.onRefresh = { [weak self] in self?.pushOverlay() }
            displays.canTranslate = { [weak self] in self?.canTranslateCurrentLyrics == true }
            wireOverlayCallbacks()
            applyOverlayPreferences()
        }
        refreshLaunchAtLoginStatus()
        refreshLocalizedStatusTexts()
    }

    func setPreferredLanguage(_ language: AppLanguage) {
        guard preferences.preferredLanguage != language else { return }
        preferences.preferredLanguage = language
        L10n.apply(language)
        persist()
        refreshLocalizedStatusTexts()
        if preferences.showsFloatingLyricsWindow { pushOverlay() }
    }

    /// Re-localize status lines after language change (hotkey monitor stays as-is).
    private func refreshLocalizedStatusTexts() {
        refreshLaunchAtLoginStatus()
        refreshHotKeyStatus()
    }

    func refreshHotKeyStatus() {
        if preferences.hotKeyEnabled && GlobalHotKeyAction.allCases.contains(where: { preferences.hotKeyBindings[$0] != nil }) {
            // Before `start()`, monitor may not be registered yet.
            if GlobalHotKeyMonitor.shared.isRegistered {
                hotKeyStatusText = L10n.t("hotkey.on")
            } else if GlobalHotKeyAction.allCases.contains(where: {
                [HotKeyRegistrationState.failed, .invalid].contains(GlobalHotKeyMonitor.shared.state(for: $0))
            }) {
                hotKeyStatusText = L10n.t("hotkey.fail")
            } else {
                hotKeyStatusText = L10n.t("hotkey.default")
            }
        } else {
            hotKeyStatusText = L10n.t("hotkey.off")
        }
    }

    func start() {
        guard !playbackCoordinator.isRunning, !manualTimelineMutationQueue.isTerminating else { return }
        NSApp.setActivationPolicy(.accessory)
        configureHotKey()
        if preferences.launchAtLogin, !LaunchAtLogin.isEnabled {
            _ = LaunchAtLogin.setEnabled(true)
            refreshLaunchAtLoginStatus()
        }
        playbackCoordinator.start { [weak self] in
            guard let self else { return .playerNotRunning }
            await self.tick()
            return self.nowPlaying
        }
        pushOverlay()
    }

    func stop() {
        stopActivity()
        tapSyncStore.flush()
    }

    /// Only accepted local writes and removals belong in the quit barrier.
    func prepareForTermination() -> Task<Void, Never>? {
        let pending = manualTimelineMutationQueue.beginTermination()
        stopActivity()
        return Task.detached(priority: .userInitiated) { [tapSyncStore] in
            await pending?.value
            tapSyncStore.flush()
        }
    }

    private func stopActivity() {
        tickRequestID &+= 1
        lyricsReload = .idle
        postMutationRefresh?.cancel()
        postMutationRefresh = nil
        cancelArtworkFetch()
        playbackCoordinator.stop()
        lyricsCoordinator.cancelFetch()
        if isFetchingLyrics {
            isFetchingLyrics = false
            lastTrackKey = nil
        }
        cancelLocalLRCImport()
        lyricsSearch.stop()
        calibration.stop()
        transientExpandTask?.cancel()
        GlobalHotKeyMonitor.shared.stop()
        displays.shutdown()
    }

    /// Global preference + a confirmed per-track correction.
    private var effectiveLyricOffset: Double {
        preferences.lyricOffsetSeconds
            + (currentTrackAutoOffsetSeconds ?? 0)
    }

    var islandSyncSummaryText: String? {
        if lyrics.availability == .plain, !lyrics.plainLines.isEmpty {
            return L10n.t("lyrics.timing_estimated")
        }
        return calibration.syncSummaryText
    }

    // MARK: - Overlay / island

    func toggleOverlay() {
        setOverlayVisible(!preferences.isOverlayVisible)
    }

    func setOverlayVisible(_ value: Bool) {
        guard preferences.isOverlayVisible != value else { return }
        preferences.isOverlayVisible = value
        persist()
        pushOverlay()
    }

    func setFloatingLyricsWindowVisible(_ visible: Bool) {
        guard preferences.showsFloatingLyricsWindow != visible else { return }
        preferences.showsFloatingLyricsWindow = visible
        persist()
        pushOverlay()
    }

    func setFloatingLyricsLocked(_ locked: Bool) {
        guard preferences.floatingLyricsLocked != locked else { return }
        preferences.floatingLyricsLocked = locked
        persist()
        pushOverlay()
    }

    func setFloatingLyricsFontSize(_ size: Double) {
        guard size.isFinite else { return }
        let value = AppPreferences.clampedFloatingLyricsFontSize(size)
        guard preferences.floatingLyricsFontSize != value else { return }
        preferences.floatingLyricsFontSize = value
        persist()
        pushOverlay()
    }

    func setFloatingLyricsFont(_ font: FloatingLyricsFont) {
        guard preferences.floatingLyricsFont != font else { return }
        preferences.floatingLyricsFont = font
        persist()
        pushOverlay()
    }

    func setFloatingLyricsColor(_ color: FloatingLyricsColor) {
        guard preferences.floatingLyricsColor != color else { return }
        preferences.floatingLyricsColor = color
        persist()
        pushOverlay()
    }

    func setFloatingLyricsWindowPosition(_ position: FloatingLyricsWindowPosition) {
        guard !preferences.floatingLyricsLocked, position.x.isFinite, position.y.isFinite,
              preferences.floatingLyricsWindowPosition != position else { return }
        preferences.floatingLyricsWindowPosition = position
        persist()
        pushOverlay()
    }

    func resetFloatingLyricsWindowPosition() {
        preferences.floatingLyricsWindowPosition = nil
        persist()
        pushOverlay()
    }

    func resetFloatingLyricsWindowSize() {
        guard preferences.floatingLyricsWindowSize != nil else { return }
        preferences.floatingLyricsWindowSize = nil
        persist()
        pushOverlay()
    }

    func setFloatingLyricsBackgroundOpacity(_ opacity: Double) {
        guard opacity.isFinite else { return }
        let bounded = min(1, max(0, opacity))
        guard preferences.floatingLyricsBackgroundOpacity != bounded else { return }
        preferences.floatingLyricsBackgroundOpacity = bounded
        persist()
        pushOverlay()
    }

    func setFloatingLyricsShadow(_ strength: Double) {
        guard strength.isFinite else { return }
        let value = AppPreferences.clampedFloatingLyricsShadow(strength)
        guard preferences.floatingLyricsShadow != value else { return }
        preferences.floatingLyricsShadow = value
        persist()
        pushOverlay()
    }

    func togglePreferExpanded() {
        setPreferExpanded(!preferences.preferExpanded)
    }

    /// Explicit setter so SwiftUI `Toggle` cannot flip state via a bare `toggle()` binding.
    func setPreferExpanded(_ value: Bool) {
        guard preferences.preferExpanded != value else { return }
        preferences.preferExpanded = value
        // Clear transient so lock state is obvious.
        if value {
            transientExpandUntil = nil
            transientExpandTask?.cancel()
        }
        persist()
        pushOverlay()
    }

    func toggleExpandOnTrackChange() {
        setExpandOnTrackChange(!preferences.expandOnTrackChange)
    }

    func setExpandOnTrackChange(_ value: Bool) {
        guard preferences.expandOnTrackChange != value else { return }
        preferences.expandOnTrackChange = value
        persist()
    }

    func setOverlayHoverMode(_ mode: OverlayHoverMode) {
        guard preferences.overlayHoverMode != mode else { return }
        preferences.overlayHoverMode = mode
        isHoveringIsland = false
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    func setShowTimingControls(_ value: Bool) {
        guard preferences.appearance.showTimingControls != value else { return }
        mutateAppearance { $0.showTimingControls = value }
    }

    /// Pulse expand / collapse for the island. Does **not** clear 「維持展開」—
    /// only `setPreferExpanded` / the dedicated toggle may change that lock.
    ///
    /// ✕ / hotkey while open → force collapse even if the cursor is still over the island.
    func toggleExpand() {
        if preferences.preferExpanded {
            return
        }
        if effectiveIslandMode == .expanded {
            collapseIslandFromUser()
            return
        }
        pulseExpand(seconds: 4.0)
    }

    /// Menu actions describe the result (expand/collapse), so an explicit collapse
    /// also releases the persistent expanded lock instead of appearing unresponsive.
    func toggleExpandFromMenu() {
        if preferences.preferExpanded {
            setPreferExpanded(false)
            collapseIslandFromUser()
            return
        }
        toggleExpand()
    }

    /// User-initiated collapse (✕ button or hotkey). Stays collapsed until the
    /// pointer leaves the hit area, so hover does not immediately re-open.
    func collapseIslandFromUser() {
        if preferences.preferExpanded { return }
        overlay.dismissHover()
        isHoveringIsland = false
        transientExpandUntil = nil
        transientExpandTask?.cancel()
        pushOverlay()
    }

    /// The controller sends transitions after applying dwell and exit delays.
    func setIslandPointerInside(_ inside: Bool) {
        guard isHoveringIsland != inside || (!inside && transientExpandUntil != nil) else { return }
        isHoveringIsland = inside
        if !inside {
            transientExpandUntil = nil
            transientExpandTask?.cancel()
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.78, blendDuration: 0)) {
            pushOverlay()
        }
    }

    func toggleClickThrough() {
        setClickThrough(!preferences.appearance.clickThrough)
    }

    func setClickThrough(_ value: Bool) {
        guard preferences.appearance.clickThrough != value else { return }
        mutateAppearance { $0.clickThrough = value }
        if value {
            isHoveringIsland = false
        }
    }

    func toggleAdjacentLines() {
        setShowAdjacentLines(!preferences.appearance.showAdjacentLines)
    }

    func setShowAdjacentLines(_ value: Bool) {
        guard preferences.appearance.showAdjacentLines != value else { return }
        mutateAppearance { $0.showAdjacentLines = value }
    }

    func toggleShowTrackTitle() {
        setShowTrackTitle(!preferences.appearance.showTrackTitle)
    }

    func setShowTrackTitle(_ value: Bool) {
        guard preferences.appearance.showTrackTitle != value else { return }
        mutateAppearance { $0.showTrackTitle = value }
    }

    func setLiquidGlassOnNotch(_ enabled: Bool) {
        mutateAppearance { $0.liquidGlassOnNotch = enabled }
    }

    func setLiquidGlassOnFloating(_ enabled: Bool) {
        mutateAppearance { $0.liquidGlassOnFloating = enabled }
    }

    func setGlassVariant(_ variant: LiquidGlassVariant) {
        mutateAppearance { $0.glassVariant = variant }
    }

    func setLyricsTheme(_ theme: LyricsTheme, for displayID: String?) {
        if let displayID {
            guard !displayID.isEmpty, preferences.screenThemes[displayID] != theme else { return }
            preferences.screenThemes[displayID] = theme
            persist()
            applyOverlayPreferences()
            pushOverlay()
        } else if preferences.appearance.theme != theme {
            mutateAppearance { $0.theme = theme }
        }
    }

    func setScreenThemeEnabled(_ enabled: Bool, for displayID: String) {
        if enabled {
            setLyricsTheme(preferences.theme(for: displayID), for: displayID)
        } else if preferences.screenThemes.removeValue(forKey: displayID) != nil {
            persist()
            applyOverlayPreferences()
            pushOverlay()
        }
    }

    func setHighlightsWords(_ enabled: Bool) {
        guard preferences.appearance.highlightsWords != enabled else { return }
        mutateAppearance { $0.highlightsWords = enabled }
    }

    func setOpacity(_ value: Double) {
        mutateAppearance { $0.opacity = value }
    }

    func setFontSize(_ value: Double) {
        mutateAppearance { $0.fontSize = value }
    }

    func setScreenPlacement(_ placement: ScreenPlacement) {
        preferences.screenPlacement = placement
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    func setVerticalOffset(_ value: Double) {
        preferences.verticalOffset = value
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    func resetOverlayLayout() {
        guard abs(preferences.verticalOffset) > 0.01
                || abs(preferences.islandExtraWidth) > 0.01
        else { return }

        preferences.verticalOffset = 0
        preferences.islandExtraWidth = 0
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    /// Reset only the preferences owned by a page. Never erase saved tracks,
    /// user-authored timelines, permissions, or other pages' display choices.
    func resetSettings(for page: SettingsTab) {
        let defaults = AppPreferences.default
        switch page {
        case .general:
            setPreferredLanguage(defaults.preferredLanguage)
            setLaunchAtLoginEnabled(defaults.launchAtLogin)
            preferences.hotKeyEnabled = defaults.hotKeyEnabled
            preferences.hotKeyBindings = defaults.hotKeyBindings
            persist()
            if playbackCoordinator.isRunning { configureHotKey() }
        case .overlay:
            preferences.isOverlayVisible = defaults.isOverlayVisible
            preferences.screenPlacement = defaults.screenPlacement
            preferences.hideInFullscreen = defaults.hideInFullscreen
            preferences.showsFloatingLyricsWindow = defaults.showsFloatingLyricsWindow
            preferences.floatingLyricsLocked = defaults.floatingLyricsLocked
            preferences.floatingLyricsWindowSize = nil
            preferences.floatingLyricsWindowPosition = nil
            preferences.preferExpanded = defaults.preferExpanded
            preferences.overlayHoverMode = defaults.overlayHoverMode
            preferences.expandOnTrackChange = defaults.expandOnTrackChange
            preferences.verticalOffset = defaults.verticalOffset
            preferences.islandExtraWidth = defaults.islandExtraWidth
            isHoveringIsland = false
            transientExpandTask?.cancel()
            transientExpandUntil = nil
            mutateAppearance {
                $0.clickThrough = defaults.appearance.clickThrough
                $0.showAdjacentLines = defaults.appearance.showAdjacentLines
                $0.showTrackTitle = defaults.appearance.showTrackTitle
                $0.showTimingControls = defaults.appearance.showTimingControls
            }
        case .lyrics:
            setAutoCalibrateLyricOffset(defaults.autoCalibrateLyricOffset)
            setShowTranslation(defaults.showTranslation)
            setTranslationTargetLanguage(defaults.translationTargetLanguage)
            setDisplayTraditionalChinese(defaults.displayTraditionalChinese)
            setLyricOffsetSeconds(defaults.lyricOffsetSeconds)
            setLyricsSourcePreference(defaults.lyricsSourcePreference)
        case .appearance:
            preferences.screenThemes = defaults.screenThemes
            preferences.floatingLyricsFontSize = defaults.floatingLyricsFontSize
            preferences.floatingLyricsFont = defaults.floatingLyricsFont
            preferences.floatingLyricsColor = defaults.floatingLyricsColor
            preferences.floatingLyricsBackgroundOpacity = defaults.floatingLyricsBackgroundOpacity
            preferences.floatingLyricsShadow = defaults.floatingLyricsShadow
            preferences.lyricColorFromArtwork = defaults.lyricColorFromArtwork
            mutateAppearance {
                $0.theme = defaults.appearance.theme
                $0.highlightsWords = defaults.appearance.highlightsWords
                $0.fontSize = defaults.appearance.fontSize
                $0.opacity = defaults.appearance.opacity
                $0.liquidGlassOnNotch = defaults.appearance.liquidGlassOnNotch
                $0.liquidGlassOnFloating = defaults.appearance.liquidGlassOnFloating
                $0.glassVariant = defaults.appearance.glassVariant
            }
        case .players:
            setPlayerSelectionPreference(defaults.playerSelectionPreference)
        }
    }

    func toggleHotKey() {
        setHotKeyEnabled(!preferences.hotKeyEnabled)
    }

    func setHotKeyEnabled(_ enabled: Bool) {
        guard preferences.hotKeyEnabled != enabled else { return }
        preferences.hotKeyEnabled = enabled
        persist()
        configureHotKey()
    }

    @discardableResult
    func setHotKeyShortcut(_ shortcut: HotKeyShortcut?, for action: GlobalHotKeyAction) -> HotKeyValidationError? {
        if let shortcut, let error = preferences.hotKeyBindings.validationError(for: shortcut, action: action) {
            return error
        }
        guard preferences.hotKeyBindings[action] != shortcut else { return nil }
        preferences.hotKeyBindings[action] = shortcut
        persist()
        configureHotKey()
        return nil
    }

    @discardableResult
    func resetHotKeyShortcut(for action: GlobalHotKeyAction) -> HotKeyValidationError? {
        setHotKeyShortcut(action.defaultShortcut, for: action)
    }

    func toggleLaunchAtLogin() {
        setLaunchAtLoginEnabled(!LaunchAtLogin.isEnabled)
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        let actual = LaunchAtLogin.isEnabled
        if actual == enabled {
            if preferences.launchAtLogin != enabled {
                preferences.launchAtLogin = enabled
                persist()
            }
            refreshLaunchAtLoginStatus()
            return
        }

        let result = LaunchAtLogin.setEnabled(enabled)
        switch result {
        case .success:
            preferences.launchAtLogin = LaunchAtLogin.isEnabled
            lastError = nil
        case .failure(let error):
            lastError = error.localizedDescription
            preferences.launchAtLogin = LaunchAtLogin.isEnabled
        }
        persist()
        refreshLaunchAtLoginStatus()
    }

    func refreshNow() {
        Task {
            await self.tick(forceLyrics: true)
        }
    }

    func clearLyricsCaches() {
        // Stop this line's request and prefetch before queuing the purge.
        // Keep its display and source so repainting won't refill the cache.
        displays.translation.cancel(keepingCurrentLine: true)
        let lyricsService = self.lyricsCoordinator.service
        let artworkService = self.artworkService
        manualTimelineMutationQueue.enqueue { [legacyResponseCache] in
            await lyricsService.clearCachedResults()
            await artworkService.clearCache()
            await TranslationService.shared.clearCache()
            legacyResponseCache?.removeAllCachedResponses()
        }
    }

    func clearStoredTrackOffsets() {
        calibration.reset(clearStoredOffsets: true)
        pushOverlay()
    }

    func clearStoredLyricsAndOffsets() {
        clearStoredManualLyrics(includingOffsetsAndCaches: true)
    }

    func clearStoredManualLyrics(includingOffsetsAndCaches: Bool = false) {
        if includingOffsetsAndCaches {
            cancelArtworkFetch()
            artworkImage = nil
        }
        lyricsCoordinator.cancelFetch()
        isFetchingLyrics = false
        displays.translation.cancel()
        calibration.reset(clearStoredOffsets: includingOffsetsAndCaches)
        tapSyncStore.clearAll()
        store.lyricsHistory.clearAll()
        clearTapSyncSession()
        let operationID = beginManualTimelineOperation(reloadAfterMutation: true)
        lyrics = .skipped
        if lyricsSearch.isActive { prepareLyricsSearch() }
        lyricsTimelineOperationStatusText = nil
        overlayLRCImportError = nil
        pushOverlay()
        let lyricsService = self.lyricsCoordinator.service
        let artworkService = self.artworkService
        manualTimelineMutationQueue.enqueue { [weak self, legacyResponseCache] in
            await lyricsService.clearStoredLyrics()
            if includingOffsetsAndCaches {
                await artworkService.clearCache()
                await TranslationService.shared.clearCache()
                legacyResponseCache?.removeAllCachedResponses()
            }
            guard let self,
                  self.manualTimelineRequestID == operationID
            else { return }
            self.refreshAfterMutation(operationID)
        }
    }

    private func refreshAfterMutation(_ operationID: Int) {
        guard !manualTimelineMutationQueue.isTerminating else { return }
        postMutationRefresh?.cancel()
        postMutationRefresh = Task { [weak self] in
            guard let self, self.manualTimelineRequestID == operationID,
                  !self.manualTimelineMutationQueue.isTerminating, !Task.isCancelled else { return }
            await self.tick(forceLyrics: true)
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Poll

    func tick(forceLyrics: Bool = false) async {
        guard !manualTimelineMutationQueue.isTerminating else { return }
        if forceLyrics { lyricsReload = .ready }
        tickRequestID &+= 1
        let requestID = tickRequestID
        defer {
            if requestID == tickRequestID, !Task.isCancelled {
                playbackCoordinator.didRefresh(nowPlaying)
            }
        }
        let previousSource = nowPlaying.source
        let previousReadyKey = nowPlaying.availability == .ready ? trackKey(nowPlaying) : nil
        let wasPlaying = nowPlaying.availability == .ready && nowPlaying.track.isPlaying
        let fetchedSnapshot = await playbackCoordinator.snapshot(
            preferredSource: preferences.playerSelectionPreference.preferredSource
        )
        guard requestID == tickRequestID, !Task.isCancelled else { return }
        let snap: NowPlayingSnapshot
        if fetchedSnapshot.availability == .ready {
            consecutiveNowPlayingErrors = 0
            playbackWarning = nil
            if applyReadyNowPlayingSnapshot(fetchedSnapshot) {
                snap = fetchedSnapshot
            } else {
                // A concurrent lyrics refresh may have already supplied a newer
                // sample for this track. Continue this tick from the applied one.
                snap = nowPlaying
            }
        } else if fetchedSnapshot.availability == .error,
                  nowPlaying.availability == .ready,
                  consecutiveNowPlayingErrors < 2
        {
            // A single AppleScript timeout/permission hiccup must not erase the
            // current lyrics, artwork, and overlay. Degrade only after three
            // consecutive failures.
            consecutiveNowPlayingErrors += 1
            playbackWarning = fetchedSnapshot.detail
            snap = nowPlaying
        } else {
            if fetchedSnapshot.availability == .error {
                consecutiveNowPlayingErrors += 1
                playbackWarning = fetchedSnapshot.detail
            } else {
                consecutiveNowPlayingErrors = 0
                playbackWarning = nil
            }
            nowPlaying = fetchedSnapshot
            playbackClock = PlaybackClock()
            snap = fetchedSnapshot
        }
        if snap.source != previousSource {
            await lyricsCoordinator.service.setPlayerSource(snap.source)
            guard requestID == tickRequestID, !Task.isCancelled else { return }
        }
        let reloadLyrics = lyricsReload == .ready
        if reloadLyrics, snap.availability == .ready {
            let revision = manualTimelineRequestID
            await lyricsCoordinator.service.clearCache(for: snap.track)
            // Do not commit the track key or overwrite a newer manual selection
            // if the cache clear yielded to another poll or timeline edit.
            guard requestID == tickRequestID, revision == manualTimelineRequestID,
                  !Task.isCancelled else { return }
        }
        let key = trackKey(snap)
        // Until a track change is committed, calibration still belongs to the
        // previous track. Never retire the incoming song's offset on its behalf.
        if snap.availability == .ready, key == lastTrackKey {
            calibration.checkAudioRoute(for: snap.track)
        }

        if lyricsSearch.isActive, key == lastTrackKey, !reloadLyrics, snap.availability == .ready,
           lyricsSearch.targetDuration != LyricsInputLimits.validDuration(snap.track.duration) {
            lyricsSearch.trackDidChange(to: snap.track, trackKey: key)
        }
        if reloadLyrics || key != lastTrackKey {
            // A non-ready player will reload on the next track-key change.
            // There is no suspension between accepting this poll and fetching.
            lyricsReload = .idle
            let previous = lastTrackKey
            lastTrackKey = key
            lyricsSearch.trackDidChange(
                to: snap.availability == .ready ? snap.track : nil,
                trackKey: snap.availability == .ready ? key : nil
            )
            if lyricsSearch.isActive, previous != key {
                lyricsSearch.previousVersion = snap.trackIdentity.flatMap { store.lyricsHistory.previous(for: $0) }
            }
            displays.translation.cancel()
            if previous != key {
                lyricsTimelineOperationStatusText = nil
                overlayLRCImportError = nil
                beginManualTimelineOperation()
                if tapSyncProject != nil {
                    clearTapSyncSession(status: L10n.t("tap_sync.track_changed"))
                }
                calibration.trackDidChange()
                cancelArtworkFetch()
                artworkImage = nil
            }
            if snap.availability == .ready {
                if reloadLyrics { cancelArtworkFetch() }
                // Clear stale lines + show loading while fetch runs.
                if previous != key {
                    lyrics = LyricsSnapshot(availability: .skipped, detail: "loading")
                }
                if previous != nil, previous != key, preferences.expandOnTrackChange {
                    pulseExpand(seconds: 2.4)
                }
                // Fetch off the poll loop so position sampling + clock keep moving.
                startLyricsFetch(for: snap.track, trackKey: key, alsoArtwork: true)
            } else {
                lyricsCoordinator.cancelFetch()
                lyrics = .skipped
                isFetchingLyrics = false
                transientExpandUntil = nil
                cancelArtworkFetch()
                artworkImage = nil
            }
        }
        if snap.availability == .ready {
            startArtworkFetch(for: snap)
        }

        // Resume can start automatic calibration, never a past manual request.
        if snap.availability == .ready,
           snap.track.isPlaying,
           !wasPlaying,
           previousReadyKey == key
        {
            calibration.startIfEnabled()
        }

        pushOverlay()
    }

    /// Background lyrics fetch. Does **not** block the poll loop / playback clock.
    @discardableResult
    func startLyricsFetch(
        for track: Track,
        trackKey key: String,
        alsoArtwork: Bool
    ) -> Task<Void, Never> {
        isFetchingLyrics = true
        pushOverlay()

        return lyricsCoordinator.fetch(track) { [weak self] result in
            guard let self, self.isCurrentLyricsRequest(key) else { return }

            self.calibration.lyricsLoaded(result, replacing: self.lyrics, for: track)
            self.lyrics = result
            self.isFetchingLyrics = false
            // Publish the completed lyrics immediately. A fresh player sample or
            // artwork request may be slow, and paused tracks have no 20 Hz display
            // tick to clear the loading state on their behalf.
            self.pushOverlay()

            // Re-sample player position so the first painted line matches “now”,
            // not the (possibly multi-second-old) position from when fetch started.
            let fresh = await self.playbackCoordinator.snapshot(
                preferredSource: self.preferences.playerSelectionPreference.preferredSource
            )
            guard self.isCurrentLyricsRequest(key) else { return }
            guard fresh.availability == .ready else {
                self.calibration.lyricsFetchLostPlayback(for: key)
                return
            }
            guard self.trackKey(fresh) == key else {
                self.calibration.lyricsFetchChangedTrack(for: key)
                return
            }
            // The extra query can start first yet finish after the regular poll
            // because each query waits for both players. Never let that older
            // same-track position replace the newer poll sample.
            _ = self.applyReadyNowPlayingSnapshot(fresh)

            self.pushOverlay()
            // Start calibration without waiting for artwork.
            self.calibration.lyricsFetchCompleted(for: key)

            if alsoArtwork {
                self.startArtworkFetch(for: self.nowPlaying)
            }
            self.pushOverlay()
        }
    }

    private func isCurrentLyricsRequest(_ key: String) -> Bool {
        !Task.isCancelled
            && lastTrackKey == key
            && trackKey(nowPlaying) == key
    }

    /// Applies a ready snapshot only when its same-track position sample is not
    /// older than the one already shown. `PlaybackClock` performs a second check
    /// against optimistic seeks and other clock-only updates.
    @discardableResult
    private func applyReadyNowPlayingSnapshot(_ snapshot: NowPlayingSnapshot) -> Bool {
        guard snapshot.availability == .ready else { return false }
        if nowPlaying.availability == .ready,
           trackKey(snapshot) == trackKey(nowPlaying),
           isOlderPositionSample(snapshot.track, than: nowPlaying.track)
        {
            return false
        }
        guard playbackClock.sample(from: snapshot.track) else { return false }
        nowPlaying = snapshot
        // A pending permission prompt or confirmation timer may outlive a
        // short pause. Invalidate it as soon as the player reports the pause.
        if !snapshot.track.isPlaying { calibration.playbackPaused() }
        return true
    }

    private func isOlderPositionSample(_ candidate: Track, than current: Track) -> Bool {
        guard let currentDate = current.positionSampledAt else { return false }
        guard let candidateDate = candidate.positionSampledAt else { return true }
        return candidateDate < currentDate
    }

    private func cancelArtworkFetch() {
        artworkRequestID &+= 1
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        artworkTrackKey = nil
        artworkRetryAfter = nil
    }

    /// Artwork has its own task so a slow download never holds up player polls
    /// or lyrics completion. Repeated polls reuse the pending same-track task.
    @discardableResult
    func startArtworkFetch(for snap: NowPlayingSnapshot) -> Task<Void, Never>? {
        guard snap.availability == .ready else {
            cancelArtworkFetch()
            artworkImage = nil
            return nil
        }
        let key = trackKey(snap)
        if key == artworkTrackKey {
            if let artworkFetchTask { return artworkFetchTask }
            if artworkImage != nil { return nil }
            if let artworkRetryAfter, artworkRetryAfter > Date() { return nil }
        }
        cancelArtworkFetch()
        artworkTrackKey = key
        let requestID = artworkRequestID
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let image: NSImage?
            if let artworkImageOverride = self.artworkImageOverride {
                image = await artworkImageOverride(snap.track, snap.source)
            } else {
                image = await self.artworkService.image(for: snap.track, source: snap.source)
            }
            guard !Task.isCancelled, self.artworkRequestID == requestID else { return }
            self.artworkFetchTask = nil
            guard self.lastTrackKey == key, self.trackKey(self.nowPlaying) == key else { return }
            self.artworkImage = image
            self.artworkRetryAfter = image == nil ? Date().addingTimeInterval(60) : nil
            self.pushOverlay()
        }
        artworkFetchTask = task
        return task
    }

    private func pulseExpand(seconds: TimeInterval) {
        guard !preferences.preferExpanded else {
            pushOverlay()
            return
        }
        transientExpandUntil = Date().addingTimeInterval(seconds)
        transientExpandTask?.cancel()
        transientExpandTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.transientExpandUntil = nil
            self.pushOverlay()
        }
        pushOverlay()
    }

    private func wireOverlayCallbacks() {
        displays.floatingLyricsWindow.onGeometryChange = { [weak self] position, size in
            guard let self else { return }
            self.preferences.floatingLyricsWindowPosition = position
            if let size { self.preferences.floatingLyricsWindowSize = size }
            self.persist()
            self.pushOverlay()
        }

        overlay.onToggleExpand = { [weak self] in
            self?.toggleExpand()
        }
        overlay.onHoverChanged = { [weak self] hovering in
            self?.setIslandPointerInside(hovering)
        }
        overlay.onPlayPause = { [weak self] in
            Task { @MainActor [weak self] in await self?.runPlayback(.playPause) }
        }
        overlay.onNext = { [weak self] in
            Task { @MainActor [weak self] in await self?.runPlayback(.next) }
        }
        overlay.onPrevious = { [weak self] in
            Task { @MainActor [weak self] in await self?.runPlayback(.previous) }
        }
        overlay.onSeek = { [weak self] seconds in
            Task { @MainActor [weak self] in await self?.runSeek(to: seconds) }
        }
        overlay.onRefreshLyrics = { [weak self] in
            self?.refreshNow()
        }
        overlay.onRecoverLyrics = { [weak self] action in
            self?.recoverOverlayLyrics(action)
        }
        overlay.onNudgeTrackOffset = { [weak self] delta in
            self?.nudgeTrackAutoOffset(by: delta)
        }
        overlay.onResetTrackOffset = { [weak self] in
            self?.clearCurrentTrackAutoOffset()
        }
        overlay.onToggleTimingControls = { [weak self] in
            guard let self else { return }
            self.setShowTimingControls(!self.preferences.appearance.showTimingControls)
        }
    }

    private func recoverOverlayLyrics(_ action: LyricsRecoveryAction) {
        guard !isImportingLocalLRC, lyricsRecoveryGuidance.actions.contains(action) else { return }
        overlayLRCImportError = nil
        switch action {
        case .search, .tapSync:
            openLyricsTool?(action)
        case .retry:
            refreshNow()
        case .importLRC:
            guard localLRCOpenPanel == nil, let target = localLRCSelection else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
            localLRCOpenPanel = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.begin { [weak self, weak panel] response in
                guard let self else { return }
                self.localLRCOpenPanel = nil
                guard response == .OK, let url = panel?.url else { return }
                if !self.importLocalLRC(from: url, for: target, reportsErrorsInOverlay: true) {
                    let alert = NSAlert()
                    alert.messageText = L10n.t("lrc_import.track_changed")
                    alert.runModal()
                    return
                }
                self.pushOverlay()
            }
        }
    }

    func runPlayback(_ command: PlaybackService.Command) async {
        let source = nowPlaying.source ?? .spotify
        do {
            try await playbackCoordinator.transport.perform(command, source: source)
            lastError = nil
            // Refresh soon so play/pause glyph and track updates feel instant.
            try? await Task.sleep(for: .milliseconds(120))
            await tick()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func runSeek(to seconds: TimeInterval) async {
        let source = nowPlaying.source ?? .spotify
        let target = nowPlaying.trackIdentity
        do {
            try await playbackCoordinator.transport.seek(to: seconds, source: source)
            lastError = nil
            // Optimistic UI update before next poll.
            if let target, target == nowPlaying.trackIdentity {
                nowPlaying.track.position = max(0, seconds)
                playbackClock.seek(to: seconds)
            }
            try? await Task.sleep(for: .milliseconds(80))
            await tick(forceLyrics: false)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func pushOverlay() {
        guard rendersOverlay, !manualTimelineMutationQueue.isTerminating else { return }
        displays.update(
            preferences: preferences, nowPlaying: nowPlaying, playbackClock: playbackClock,
            isRunning: playbackCoordinator.isRunning, lyrics: lyrics, isFetchingLyrics: isFetchingLyrics,
            isImportingLocalLRC: isImportingLocalLRC, importError: overlayLRCImportError,
            artworkImage: artworkImage, artworkAccent: artworkAccent, mode: effectiveIslandMode,
            trackOffset: calibration.currentOffset?.offsetSeconds, syncStatus: islandSyncSummaryText,
            recovery: lyricsRecoveryGuidance.actions
        )
    }

    // MARK: - Translation

    private var canTranslateCurrentLyrics: Bool {
        preferences.allowsTranslation(of: lyrics) && !isFetchingLyrics && nowPlaying.availability == .ready
    }

    func setShowTranslation(_ value: Bool) {
        guard preferences.showTranslation != value else { return }
        preferences.showTranslation = value
        if !value { preferences.allowLocalLyricsTranslation = false }
        persist()
        if !value { displays.translation.cancel() }
        pushOverlay()
    }

    func setAllowLocalLyricsTranslation(_ value: Bool) {
        guard preferences.showTranslation, preferences.allowLocalLyricsTranslation != value else { return }
        preferences.allowLocalLyricsTranslation = value
        persist()
        if !preferences.allowsTranslation(of: lyrics) { displays.translation.cancel() }
        pushOverlay()
    }

    func setTranslationTargetLanguage(_ code: String) {
        guard preferences.translationTargetLanguage != code else { return }
        preferences.translationTargetLanguage = code
        displays.translation.cancel()
        persist()
        pushOverlay()
    }

    func setLyricsSourcePreference(_ pref: LyricsSourcePreference) {
        guard preferences.lyricsSourcePreference != pref else { return }
        preferences.lyricsSourcePreference = pref
        persist()
        Task {
            await lyricsCoordinator.service.setPreference(pref)
            await tick(forceLyrics: true)
        }
    }

    func setPlayerSelectionPreference(_ preference: PlayerSelectionPreference) {
        guard preferences.playerSelectionPreference != preference else { return }
        preferences.playerSelectionPreference = preference
        persist()
        Task { await tick(forceLyrics: false) }
    }

    // MARK: - Local LRC import

    var localLRCSelection: LocalLRCSelection? {
        nowPlaying.trackIdentity.map { LocalLRCSelection(identity: $0, revision: manualTimelineRequestID) }
    }

    @discardableResult
    func importLocalLRC(
        from fileURL: URL, for target: LocalLRCSelection?, reportsErrorsInOverlay: Bool = false
    ) -> Bool {
        guard let target, target == localLRCSelection else {
            lyricsTimelineOperationStatusText = L10n.t("lrc_import.track_changed")
            return false
        }
        importLocalLRC(from: fileURL, reportsErrorsInOverlay: reportsErrorsInOverlay)
        return true
    }

    func importLocalLRC(from fileURL: URL, reportsErrorsInOverlay: Bool = false) {
        guard nowPlaying.availability == .ready else {
            lyricsTimelineOperationStatusText = L10n.t("lrc_import.no_track")
            return
        }
        guard !isImportingLocalLRC else { return }
        overlayLRCImportError = nil

        let track = nowPlaying.track
        let source = nowPlaying.source
        let expectedTrackKey = trackKey(nowPlaying)
        let importer = localLRCImporter
        let importOverride = localLRCImportOverride
        // A failed import must not discard a pending return to automatic lyrics.
        let operationID = beginManualTimelineOperation(reloadAfterMutation: lyricsReload != .idle)
        isImportingLocalLRC = true
        lyricsTimelineOperationStatusText = L10n.t("lrc_import.reading")

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.manualTimelineRequestID == operationID {
                    self.isImportingLocalLRC = false
                    self.localLRCImportTask = nil
                    if self.lyricsReload == .afterMutation, !Task.isCancelled {
                        // The clear may still be queued. Only schedule a refresh
                        // after it commits, without blocking quit on the fetch.
                        self.manualTimelineMutationQueue.enqueue { [weak self] in
                            guard let self, self.manualTimelineRequestID == operationID,
                                  self.lyricsReload == .afterMutation,
                                  self.trackKey(self.nowPlaying) == expectedTrackKey else { return }
                            self.refreshAfterMutation(operationID)
                        }
                    }
                    self.pushOverlay()
                }
            }
            do {
                let imported: LocalLRCImportResult
                if let importOverride {
                    imported = try await importOverride(fileURL)
                } else {
                    imported = try await Task.detached(priority: .userInitiated) {
                        try importer.load(from: fileURL)
                    }.value
                }
                try Task.checkCancellation()
                guard self.manualTimelineRequestID == operationID else { return }
                guard self.nowPlaying.availability == .ready,
                      self.trackKey(self.nowPlaying) == expectedTrackKey
                else {
                    self.lyricsTimelineOperationStatusText = L10n.t(
                        "lrc_import.track_changed"
                    )
                    return
                }

                // A same-track provider fetch is validated only by track key.
                // Stop it before pinning the local file so it cannot overwrite
                // the explicit selection when its network response arrives.
                self.lyricsCoordinator.cancelFetch()
                self.isFetchingLyrics = false
                self.calibration.cancelLyricsRequest()

                let lyricsService = self.lyricsCoordinator.service
                let persistence = self.manualTimelineMutationQueue.enqueue { [weak self] in
                    guard let self,
                          self.manualTimelineRequestID == operationID,
                          self.nowPlaying.availability == .ready,
                          self.trackKey(self.nowPlaying) == expectedTrackKey
                    else { return }
                    guard self.preserveLyricsVersion(replacingWith: imported.snapshot) else { return }
                    self.tapSyncStore.remove(for: track, source: source)
                    self.clearTapSyncSession()
                    let applied = await lyricsService.apply(
                        importedLRC: imported,
                        to: track,
                        source: source
                    )
                    guard self.manualTimelineRequestID == operationID else { return }
                    guard self.nowPlaying.availability == .ready,
                          self.trackKey(self.nowPlaying) == expectedTrackKey
                    else {
                        self.lyricsTimelineOperationStatusText = L10n.t(
                            "lrc_import.track_changed"
                        )
                        return
                    }

                    self.lyricsReload = .idle
                    self.replaceCurrentLyricsTimeline(with: applied, for: track)
                    self.lyricsTimelineOperationStatusText = L10n.t(
                        "lrc_import.success",
                        imported.metadata.originalFileName,
                        imported.metadata.usableTimedLineCount
                    )
                }
                await persistence.value
            } catch is CancellationError {
                return
            } catch let error as LocalLRCImportError {
                guard self.manualTimelineRequestID == operationID else { return }
                let message = self.localLRCImportMessage(for: error)
                self.lyricsTimelineOperationStatusText = message
                if reportsErrorsInOverlay { self.overlayLRCImportError = message }
            } catch {
                guard self.manualTimelineRequestID == operationID else { return }
                let message = L10n.t("lrc_import.unreadable")
                self.lyricsTimelineOperationStatusText = message
                if reportsErrorsInOverlay { self.overlayLRCImportError = message }
            }
        }
        localLRCImportTask = task
    }

    func reportLocalLRCSelectionError(_ error: Error) {
        if let cocoaError = error as? CocoaError,
           cocoaError.code == .userCancelled
        {
            return
        }
        lyricsTimelineOperationStatusText = L10n.t("lrc_import.picker_failed")
    }

    private func localLRCImportMessage(for error: LocalLRCImportError) -> String {
        switch error {
        case .unsupportedFileExtension:
            return L10n.t("lrc_import.wrong_extension")
        case .fileTooLarge:
            return L10n.t("lrc_import.too_large")
        case .unsupportedEncoding:
            return L10n.t("lrc_import.unsupported_encoding")
        case .noTimedLyrics, .noUsableTimedLyrics:
            return L10n.t("lrc_import.no_timed_lyrics")
        case .notFileURL, .notRegularFile, .unreadableFile:
            return L10n.t("lrc_import.unreadable")
        case .emptyFile, .invalidTextContent, .tooManySourceLines,
             .lineTooLong, .tooManyTimedLines:
            return L10n.t("lrc_import.invalid")
        }
    }

    private func cancelLocalLRCImport() {
        localLRCImportTask?.cancel()
        localLRCImportTask = nil
        isImportingLocalLRC = false
    }

    /// Starts a mutually exclusive manual-timeline mutation. Canceling first
    /// keeps a superseded local-file task from leaving the import UI busy or
    /// publishing an error over a newer Tap Sync/search action.
    @discardableResult
    private func beginManualTimelineOperation(reloadAfterMutation: Bool = false) -> Int {
        lyricsReload = reloadAfterMutation ? .afterMutation : .idle
        postMutationRefresh?.cancel()
        postMutationRefresh = nil
        cancelLocalLRCImport()
        manualTimelineRequestID &+= 1
        return manualTimelineRequestID
    }

    /// Internal completion barrier used by deterministic integration tests.
    func waitForManualTimelinePersistence() async {
        await manualTimelineMutationQueue.waitForIdle()
        await postMutationRefresh?.value
        tapSyncStore.flush()
    }

    private func replaceCurrentLyricsTimeline(
        with snapshot: LyricsSnapshot,
        for track: Track
    ) {
        calibration.timelineEdited(snapshot, replacing: lyrics, for: track)
        lyrics = snapshot
        displays.translation.cancel()
        pushOverlay()
    }

    // MARK: - Tap Sync

    func prepareTapSync() {
        guard nowPlaying.availability == .ready else {
            clearTapSyncSession(status: L10n.t("tap_sync.no_track"))
            return
        }

        let track = nowPlaying.track
        let source = nowPlaying.source
        let key = trackKey(nowPlaying)
        beginManualTimelineOperation()
        do {
            let project: TapSyncProject
            if let existing = tapSyncStore.project(
                for: track,
                source: source,
                matching: lyrics
            ) {
                project = existing
            } else if lyrics.availability == .plain, !lyrics.plainLines.isEmpty {
                project = try tapSyncStore.prepare(
                    for: track,
                    source: source,
                    lyrics: lyrics
                )
            } else {
                clearTapSyncSession(status: L10n.t("tap_sync.needs_plain_lyrics"))
                return
            }

            lyricsCoordinator.cancelFetch()
            isFetchingLyrics = false
            calibration.cancelLyricsRequest()
            tapSyncProject = project
            tapSyncTargetTrackKey = key
            tapSyncSelectedLineIndex = project.nextUnanchoredLineIndex()
                ?? project.nonEmptyLineIndices.first
            tapSyncStatusText = project.anchors.isEmpty
                ? L10n.t("tap_sync.ready")
                : L10n.t(
                    "tap_sync.progress",
                    project.anchors.count,
                    project.nonEmptyLineIndices.count
                )

            if let resolved = lyricsCoordinator.autosave(project, for: track, source: source) {
                replaceCurrentLyricsTimeline(with: resolved, for: track)
            }
        } catch {
            clearTapSyncSession(status: tapSyncMessage(for: error))
        }
    }

    func selectTapSyncLine(_ lineIndex: Int) {
        guard let project = tapSyncProject,
              project.nonEmptyLineIndices.contains(lineIndex)
        else { return }
        tapSyncSelectedLineIndex = lineIndex
    }

    func moveTapSyncSelection(by delta: Int) {
        guard let project = tapSyncProject, !project.nonEmptyLineIndices.isEmpty else { return }
        let indices = project.nonEmptyLineIndices
        let current = tapSyncSelectedLineIndex.flatMap { indices.firstIndex(of: $0) } ?? 0
        let next = min(indices.count - 1, max(0, current + delta))
        tapSyncSelectedLineIndex = indices[next]
    }

    func recordTapSyncAnchorNow() {
        guard validateTapSyncContext(),
              var project = tapSyncProject,
              let lineIndex = tapSyncSelectedLineIndex
        else { return }

        let rawPosition = playbackClock.position()
        let playbackTime = min(
            project.trackDuration ?? rawPosition,
            max(0, rawPosition)
        )
        do {
            beginManualTimelineOperation()
            try project.recordOrReplaceAnchor(
                lineIndex: lineIndex,
                playbackTime: playbackTime
            )
            tapSyncStore.set(project)
            tapSyncProject = project
            if let resolved = lyricsCoordinator.autosave(project, for: nowPlaying.track, source: nowPlaying.source),
               nowPlaying.availability == .ready {
                replaceCurrentLyricsTimeline(with: resolved, for: nowPlaying.track)
            }
            tapSyncSelectedLineIndex = project.nextUnanchoredLineIndex(after: lineIndex)
                ?? project.nextUnanchoredLineIndex()
            let progress = L10n.t(
                "tap_sync.progress",
                project.anchors.count,
                project.nonEmptyLineIndices.count
            )
            tapSyncStatusText = progress
            lyricsTimelineOperationStatusText = progress
        } catch {
            tapSyncStatusText = tapSyncMessage(for: error)
        }
    }

    func undoTapSyncAnchor() {
        guard validateTapSyncContext(), var project = tapSyncProject else { return }
        guard project.undoLastEdit() else { return }
        beginManualTimelineOperation()
        tapSyncStore.set(project)
        tapSyncProject = project
        let resolved = lyricsCoordinator.autosave(project, for: nowPlaying.track, source: nowPlaying.source)
        if nowPlaying.availability == .ready {
            replaceCurrentLyricsTimeline(with: resolved ?? project.baseLyrics, for: nowPlaying.track)
        }
        tapSyncSelectedLineIndex = project.nextUnanchoredLineIndex()
            ?? project.nonEmptyLineIndices.first
        tapSyncStatusText = project.anchors.isEmpty
            ? L10n.t("tap_sync.ready")
            : L10n.t(
                "tap_sync.progress",
                project.anchors.count,
                project.nonEmptyLineIndices.count
            )
        lyricsTimelineOperationStatusText = tapSyncStatusText
    }

    func resetTapSyncProject() {
        guard validateTapSyncContext(), var project = tapSyncProject,
              nowPlaying.availability == .ready
        else { return }
        let track = nowPlaying.track
        let source = nowPlaying.source
        beginManualTimelineOperation()
        project.reset()
        tapSyncStore.set(project)
        tapSyncProject = project
        tapSyncSelectedLineIndex = project.nonEmptyLineIndices.first
        replaceCurrentLyricsTimeline(with: project.baseLyrics, for: track)
        tapSyncStatusText = L10n.t("tap_sync.reset_done")
        lyricsTimelineOperationStatusText = tapSyncStatusText
        lyricsCoordinator.autosave(project, for: track, source: source)
    }

    func finishTapSync() {
        guard validateTapSyncContext(), let project = tapSyncProject,
              !project.anchors.isEmpty, nowPlaying.availability == .ready
        else {
            tapSyncStatusText = L10n.t("tap_sync.no_anchors")
            return
        }
        let track = nowPlaying.track
        let source = nowPlaying.source
        beginManualTimelineOperation()
        do {
            let snapshot = try project.syncedSnapshot()
            tapSyncStore.set(project)
            replaceCurrentLyricsTimeline(with: snapshot, for: track)
            lyricsCoordinator.persist(snapshot, for: track, source: source)
            let complete = project.anchors.count == project.nonEmptyLineIndices.count
            let message = complete
                ? L10n.t("tap_sync.completed", project.anchors.count)
                : L10n.t(
                    "tap_sync.saved_partial",
                    project.anchors.count,
                    project.nonEmptyLineIndices.count
                )
            tapSyncStatusText = message
            lyricsTimelineOperationStatusText = message
        } catch {
            tapSyncStatusText = tapSyncMessage(for: error)
        }
    }

    func endTapSyncSession() {
        tapSyncProject = nil
        tapSyncSelectedLineIndex = nil
        tapSyncTargetTrackKey = nil
    }

    func tapSyncTogglePlayback() {
        guard validateTapSyncContext() else { return }
        let expectedKey = tapSyncTargetTrackKey
        Task { [weak self] in
            guard let self,
                  self.tapSyncTargetTrackKey == expectedKey,
                  self.validateTapSyncContext()
            else { return }
            await self.runPlayback(.playPause)
        }
    }

    func tapSyncSeekToStart() {
        guard validateTapSyncContext() else { return }
        let expectedKey = tapSyncTargetTrackKey
        Task { [weak self] in
            guard let self,
                  self.tapSyncTargetTrackKey == expectedKey,
                  self.validateTapSyncContext()
            else { return }
            await self.runSeek(to: 0)
        }
    }

    func tapSyncSeekBackward() {
        guard validateTapSyncContext() else { return }
        let expectedKey = tapSyncTargetTrackKey
        let target = max(0, playbackClock.position() - 5)
        Task { [weak self] in
            guard let self,
                  self.tapSyncTargetTrackKey == expectedKey,
                  self.validateTapSyncContext()
            else { return }
            await self.runSeek(to: target)
        }
    }

    private func validateTapSyncContext() -> Bool {
        guard nowPlaying.availability == .ready,
              let expected = tapSyncTargetTrackKey,
              trackKey(nowPlaying) == expected,
              let project = tapSyncProject,
              project.trackKey
                == TrackIdentity(track: nowPlaying.track, source: nowPlaying.source).storageKey
        else {
            clearTapSyncSession(status: L10n.t("tap_sync.track_changed"))
            return false
        }
        guard project.matches(
            lyrics: lyrics,
            duration: nowPlaying.track.duration
        ) else {
            clearTapSyncSession(status: L10n.t("tap_sync.lyrics_changed"))
            return false
        }
        return true
    }

    private func clearTapSyncSession(status: String? = nil) {
        tapSyncProject = nil
        tapSyncSelectedLineIndex = nil
        tapSyncTargetTrackKey = nil
        tapSyncStatusText = status
    }

    private func tapSyncMessage(for error: Error) -> String {
        guard let error = error as? TapSyncProjectError else {
            return L10n.t("tap_sync.invalid_project")
        }
        switch error {
        case .nonMonotonicAnchor:
            return L10n.t("tap_sync.non_monotonic")
        case .invalidPlaybackTime:
            return L10n.t("tap_sync.invalid_time")
        case .noAnchors:
            return L10n.t("tap_sync.no_anchors")
        case .lyricsFingerprintMismatch:
            return L10n.t("tap_sync.lyrics_changed")
        case .unsupportedLyrics, .noUsableLines, .missingLyricsFingerprint,
             .invalidLineIndex, .emptyLyricLine, .corruptProject:
            return L10n.t("tap_sync.invalid_project")
        }
    }

    // MARK: - Manual search

    /// Snapshot the exact visible version before detaching its editable project.
    /// Never replace useful history with a loading state or duplicate selection.
    private func preserveLyricsVersion(replacingWith replacement: LyricsSnapshot?) -> Bool {
        guard let identity = nowPlaying.trackIdentity else { return false }
        let project = tapSyncStore.latest(for: nowPlaying.track, source: nowPlaying.source)
        let snapshot: LyricsSnapshot
        if let project, !project.anchors.isEmpty, let synced = try? project.syncedSnapshot() {
            snapshot = synced
        } else if [.synced, .plain, .instrumental].contains(lyrics.availability) {
            snapshot = lyrics
        } else if let project {
            snapshot = project.baseLyrics
        } else {
            return true
        }
        if project == nil {
            if let replacement, snapshot.hasSameLyrics(as: replacement)
                || snapshot.hasSameLyrics(as: LyricsService.applyTimelineAlignment(replacement, track: nowPlaying.track)) {
                return true
            }
            if replacement == nil && snapshot.selectionReason != .manuallySelected { return true }
            // A second selection can arrive after the first detached the project
            // but before its asynchronous pin reached the display. Keep the
            // editable copy instead of replacing it with the same lyrics alone.
            if let previous = store.lyricsHistory.previous(for: identity),
               previous.project != nil, previous.snapshot.hasSameLyrics(as: snapshot) {
                return true
            }
        }
        let version = LyricsHistoryStore.Version(snapshot: snapshot, project: project)
        guard store.lyricsHistory.save(version, for: identity) else {
            lyricsTimelineOperationStatusText = L10n.t("search.backup_failed")
            lyricsSearch.error = lyricsTimelineOperationStatusText
            return false
        }
        if lyricsSearch.isActive { lyricsSearch.previousVersion = version }
        return true
    }

    /// Restoring is a manual selection. Save the outgoing version first so the
    /// same control can also undo an accidental restore.
    @discardableResult
    func restorePreviousLyrics() -> Bool {
        guard let identity = nowPlaying.trackIdentity,
              lyricsSearch.canApply(to: trackKey(nowPlaying)),
              let version = store.lyricsHistory.previous(for: identity),
              !isImportingLocalLRC, !isFetchingLyrics,
              preserveLyricsVersion(replacingWith: version.snapshot)
        else { return false }
        let track = nowPlaying.track
        let source = nowPlaying.source
        beginManualTimelineOperation()
        lyricsCoordinator.cancelFetch()
        calibration.cancelLyricsRequest()
        clearTapSyncSession()
        if let project = version.project {
            tapSyncStore.set(project.restored())
        } else {
            tapSyncStore.remove(for: track, source: source)
        }
        var restored = version.snapshot
        restored.selectionReason = .manuallySelected
        replaceCurrentLyricsTimeline(with: restored, for: track)
        lyricsCoordinator.persist(restored, for: track, source: source)
        lyricsTimelineOperationStatusText = L10n.t("search.restored")
        return true
    }

    func prepareLyricsSearch() {
        let ready = nowPlaying.availability == .ready
        lyricsSearch.prepare(
            for: ready ? nowPlaying.track : nil,
            trackKey: ready ? trackKey(nowPlaying) : nil
        )
        lyricsSearch.previousVersion = nowPlaying.trackIdentity.flatMap { store.lyricsHistory.previous(for: $0) }
    }

    func runLyricsSearch() {
        lyricsSearch.run(using: lyricsCoordinator.service)
    }

    func stopLyricsSearch() {
        lyricsSearch.stop()
    }

    /// Explicitly removes a manual pin. Ordinary refreshes intentionally keep
    /// the user's selected lyrics.
    @discardableResult
    func useAutomaticLyrics() -> Bool {
        guard nowPlaying.availability == .ready,
              !lyricsSearch.isActive || lyricsSearch.canApply(to: trackKey(nowPlaying)),
              preserveLyricsVersion(replacingWith: nil) else { return false }
        let track = nowPlaying.track
        let source = nowPlaying.source
        let expectedTrackKey = trackKey(nowPlaying)
        let operationID = beginManualTimelineOperation(reloadAfterMutation: true)
        tapSyncStore.remove(for: track, source: nowPlaying.source)
        clearTapSyncSession()
        lyricsCoordinator.cancelFetch()
        isFetchingLyrics = false
        let lyricsService = self.lyricsCoordinator.service
        manualTimelineMutationQueue.enqueue { [weak self] in
            await lyricsService.removePinnedLyrics(for: track, source: source)
            guard let self else { return }
            guard self.nowPlaying.availability == .ready,
                  self.trackKey(self.nowPlaying) == expectedTrackKey,
                  self.manualTimelineRequestID == operationID
            else { return }
            self.refreshAfterMutation(operationID)
        }
        return true
    }

    @discardableResult
    func applyLyricsSearchHit(_ hit: LyricsSearchHit) -> Bool {
        guard nowPlaying.availability == .ready else { return false }
        let currentTrackKey = trackKey(nowPlaying)
        guard lyricsSearch.canApply(to: currentTrackKey) else {
            lyricsSearch.trackDidChange(
                to: nowPlaying.track,
                trackKey: currentTrackKey
            )
            return false
        }
        guard lyricsSearch.canApply(hit, to: currentTrackKey),
              preserveLyricsVersion(replacingWith: hit.snapshot) else { return false }
        // A same-track automatic fetch is validated only by track key. Cancel it
        // before pinning a manual result so it cannot arrive later and overwrite
        // the user's chosen timeline.
        lyricsCoordinator.cancelFetch()
        isFetchingLyrics = false
        pushOverlay()
        let track = nowPlaying.track
        let source = nowPlaying.source
        let expectedTrackKey = trackKey(nowPlaying)
        let operationID = beginManualTimelineOperation()
        tapSyncStore.remove(for: track, source: nowPlaying.source)
        clearTapSyncSession()
        let lyricsService = self.lyricsCoordinator.service
        manualTimelineMutationQueue.enqueue { [weak self] in
            let applied = await lyricsService.apply(
                hit: hit,
                to: track,
                source: source
            )
            guard let self,
                  self.trackKey(self.nowPlaying) == expectedTrackKey,
                  self.manualTimelineRequestID == operationID
            else { return }
            self.calibration.lyricsSelected(applied, for: track)
            self.lyrics = applied
            self.displays.translation.cancel()
            self.pushOverlay()
            if applied.availability == .synced {
                self.calibration.startIfEnabled()
            }
        }
        return true
    }

    func setDisplayTraditionalChinese(_ value: Bool) {
        guard preferences.displayTraditionalChinese != value else { return }
        preferences.displayTraditionalChinese = value
        persist()
        pushOverlay()
    }

    func setLyricOffsetSeconds(_ value: Double) {
        let clamped = min(5, max(-5, value))
        guard abs(preferences.lyricOffsetSeconds - clamped) > 0.000_1 else { return }
        calibration.cancelForTimingEdit()
        preferences.lyricOffsetSeconds = clamped
        persist()
        pushOverlay()
    }

    /// Nudge lyric timeline by a fixed step (hotkey ⌘⇧] / ⌘⇧[).
    func nudgeLyricOffset(by seconds: Double) {
        setLyricOffsetSeconds(preferences.lyricOffsetSeconds + seconds)
    }

    func resetLyricOffset() {
        setLyricOffsetSeconds(0)
    }

    func setAutoCalibrateLyricOffset(_ value: Bool) {
        if preferences.autoCalibrateLyricOffset != value {
            preferences.autoCalibrateLyricOffset = value
            persist()
        } else if value || !calibration.hasManualRequest {
            return
        }
        if value {
            calibration.startIfEnabled()
        } else {
            calibration.disable()
        }
    }

    func recalibrateCurrentTrackOffset() {
        let key = trackKey(nowPlaying)
        calibration.recalibrate(trackKey: key) { track in
            startLyricsFetch(for: track, trackKey: key, alsoArtwork: false)
        }
    }

    func clearCurrentTrackAutoOffset() {
        calibration.clearOffset()
    }

    func nudgeTrackAutoOffset(by seconds: Double) {
        calibration.nudgeOffset(by: seconds)
    }

    func alignOffsetToNextLineNow() {
        calibration.alignToNextLine()
    }

    func setHideInFullscreen(_ value: Bool) {
        guard preferences.hideInFullscreen != value else { return }
        preferences.hideInFullscreen = value
        persist()
        pushOverlay()
    }

    func setLyricColorFromArtwork(_ value: Bool) {
        guard preferences.lyricColorFromArtwork != value else { return }
        preferences.lyricColorFromArtwork = value
        persist()
        pushOverlay()
    }

    func setIslandExtraWidth(_ value: Double) {
        let clamped = min(120, max(0, value))
        guard abs(preferences.islandExtraWidth - clamped) > 0.01 else { return }
        preferences.islandExtraWidth = clamped
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    private func mutateAppearance(_ body: (inout OverlayAppearance) -> Void) {
        body(&preferences.appearance)
        preferences.appearance = OverlayAppearance(
            opacity: preferences.appearance.opacity,
            fontSize: preferences.appearance.fontSize,
            showTrackTitle: preferences.appearance.showTrackTitle,
            showAdjacentLines: preferences.appearance.showAdjacentLines,
            clickThrough: preferences.appearance.clickThrough,
            liquidGlassOnNotch: preferences.appearance.liquidGlassOnNotch,
            liquidGlassOnFloating: preferences.appearance.liquidGlassOnFloating,
            glassVariant: preferences.appearance.glassVariant,
            showTimingControls: preferences.appearance.showTimingControls,
            theme: preferences.appearance.theme,
            highlightsWords: preferences.appearance.highlightsWords
        )
        persist()
        applyOverlayPreferences()
        pushOverlay()
    }

    private func applyOverlayPreferences() {
        guard rendersOverlay else { return }
        overlay.apply(
            appearance: preferences.appearance,
            screenPlacement: preferences.screenPlacement,
            verticalOffset: preferences.verticalOffset,
            islandExtraWidth: preferences.islandExtraWidth,
            hoverMode: preferences.overlayHoverMode,
            screenThemes: preferences.screenThemes
        )
    }

    private func persist() {
        store.save(preferences)
    }

    private func configureHotKey() {
        let monitor = GlobalHotKeyMonitor.shared
        if preferences.hotKeyEnabled {
            monitor.onToggleVisibility = { [weak self] in self?.toggleOverlay() }
            monitor.onToggleExpand = { [weak self] in self?.toggleExpand() }
            monitor.onLyricDelayPlus = { [weak self] in self?.nudgeLyricOffset(by: 0.5) }
            monitor.onLyricDelayMinus = { [weak self] in self?.nudgeLyricOffset(by: -0.5) }
            monitor.onToggleDesktopLyrics = { [weak self] in
                guard let self else { return }
                self.setFloatingLyricsWindowVisible(!self.preferences.showsFloatingLyricsWindow)
            }
            monitor.onToggleDesktopLock = { [weak self] in
                guard let self, self.preferences.showsFloatingLyricsWindow else { return }
                self.setFloatingLyricsLocked(!self.preferences.floatingLyricsLocked)
            }
            monitor.start(bindings: preferences.hotKeyBindings)
        } else {
            monitor.stop()
            monitor.onToggleVisibility = nil
            monitor.onToggleExpand = nil
            monitor.onLyricDelayPlus = nil
            monitor.onLyricDelayMinus = nil
            monitor.onToggleDesktopLyrics = nil
            monitor.onToggleDesktopLock = nil
        }
        refreshLocalizedStatusTexts()
    }

    func refreshLaunchAtLoginStatus() {
        switch LaunchAtLogin.status {
        case .enabled:
            launchAtLoginStatusText = L10n.t("login.on")
        case .disabled:
            launchAtLoginStatusText = L10n.t("login.off")
        case .requiresApproval:
            launchAtLoginStatusText = L10n.t("login.approval")
        case .notAvailable(let message):
            // Prefer localized “need packaged app” when message matches the known case.
            if message.contains("swift run") || message.contains("Lyrinotch.app") {
                launchAtLoginStatusText = L10n.t("login.need_app")
            } else {
                launchAtLoginStatusText = message
            }
        }
    }

    private func trackKey(_ snap: NowPlayingSnapshot) -> String {
        switch snap.availability {
        case .ready:
            return "ready|\(TrackIdentity(track: snap.track, source: snap.source).storageKey)"
        case .playerNotRunning, .noTrack, .error:
            return snap.availability.rawValue
        }
    }
}
