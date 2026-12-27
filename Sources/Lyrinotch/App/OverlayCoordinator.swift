import AppKit
import SwiftUI
import LyrinotchCore

/// The island and the desktop panel share one playhead, one converted
/// timeline and one translation request. Each display decides its visibility.
@MainActor
final class OverlayCoordinator {
    let overlay = NotchOverlayController()
    let floatingLyricsWindow = FloatingLyricsWindowController()
    let translation: TranslationCoordinator
    private let displayScheduler = OverlayUpdateScheduler()
    private var cache = LyricsDisplayCache()
    var onRefresh: @MainActor () -> Void = {}
    var canTranslate: @MainActor () -> Bool = { false }

    init(translate: @escaping TranslationCoordinator.Translate) {
        self.translation = TranslationCoordinator(translate: translate)
    }

    func timelineChanged() {
        cache.invalidate()
        translation.cancel()
    }

    func shutdown() {
        displayScheduler.cancel()
        timelineChanged()
        overlay.shutdown()
        floatingLyricsWindow.shutdown()
    }

    private func showsIsland(_ preferences: AppPreferences, player: NowPlayingSnapshot) -> Bool {
        // Check the cheap gates before probing fullscreen occupancy.
        guard preferences.isOverlayVisible, player.availability == .ready else { return false }
        if preferences.hideInFullscreen,
           let screen = ScreenSelector.screen(for: preferences.screenPlacement),
           screen.lyrinotchLooksFullscreenOccupied {
            return false
        }
        return true
    }

    func update(
        preferences: AppPreferences, nowPlaying: NowPlayingSnapshot, playbackClock: PlaybackClock,
        isRunning: Bool, lyrics: LyricsSnapshot, isFetchingLyrics: Bool,
        isImportingLocalLRC: Bool, importError: String?,
        artworkImage: NSImage?, artworkAccent: Color?, mode: IslandMode,
        trackOffset: Double?, syncStatus: @autoclosure () -> String?,
        recovery: @autoclosure () -> [LyricsRecoveryAction]
    ) {
        let visible = showsIsland(preferences, player: nowPlaying)
        if !visible, overlay.isVisible {
            overlay.setVisible(false)
            overlay.update(
                track: .empty, lines: [], position: 0, lyricsAvailability: .skipped,
                statusMessage: nil, islandMode: .collapsed
            )
        }
        guard visible || preferences.showsFloatingLyricsWindow else {
            floatingLyricsWindow.hide()
            displayScheduler.cancel()
            translation.cancel()
            return
        }

        let rawPosition = playbackClock.position()
        let adjusted = rawPosition + preferences.lyricOffsetSeconds + (trackOffset ?? 0)
        let position = max(0, adjusted)
        var track = nowPlaying.availability == .ready ? nowPlaying.track : .empty
        track.position = rawPosition
        let lines = cache.display(
            snapshot: lyrics, duration: track.duration, traditional: preferences.displayTraditionalChinese
        )
        let enabled = preferences.allowsTranslation(of: lyrics)
        let active = enabled || preferences.showsFloatingLyricsWindow
            ? LyricLine.activeIndex(in: lines, at: position) : nil
        var status = isFetchingLyrics ? L10n.t("status.loading_lyrics")
            : importError ?? statusMessage(for: nowPlaying, lyrics: lyrics)
        if preferences.displayTraditionalChinese, let message = status {
            status = TrackQueryNormalizer.traditionalChinese(message)
        }
        let target = preferences.translationTargetLanguage
        let text = enabled && !isFetchingLyrics ? translation.text(for: active, target: target) : nil
        if visible {
            overlay.update(
                track: track, lines: lines, position: position, lyricsAvailability: lyrics.availability,
                statusMessage: status, islandMode: mode, expandLocked: preferences.preferExpanded,
                playerSource: nowPlaying.source, artwork: artworkImage,
                lyricAccent: preferences.lyricColorFromArtwork ? artworkAccent : nil,
                translationText: text, isLoadingLyrics: isFetchingLyrics, syncStatusText: syncStatus(),
                trackOffsetSeconds: trackOffset ?? 0, hasTrackOffset: trackOffset != nil,
                reservesTranslationSpace: enabled,
                recoveryActions: lyrics.availability == .synced || lyrics.availability == .instrumental ? [] : recovery(),
                isImportingLyrics: isImportingLocalLRC
            )
            overlay.setVisible(true)
        }
        let floatingVisible = updateFloatingLyricsWindow(
            preferences: preferences, nowPlaying: nowPlaying, isFetchingLyrics: isFetchingLyrics,
            lines: lines, activeIndex: active, position: position, status: status,
            translation: text, reservesTranslationSpace: enabled
        )
        // Wait for both windows to resolve fullscreen suppression before
        // sending even the first line to the translation service.
        if (visible || floatingVisible) && enabled {
            translation.update(
                lines: cache.raw(snapshot: lyrics, duration: track.duration),
                index: active, target: target, isAllowed: canTranslate, onChange: onRefresh
            )
        } else {
            translation.cancel()
        }

        let atEnd = playbackClock.duration.map { $0 > 0 && rawPosition >= $0 } ?? false
        let delay = OverlayUpdatePolicy.nextDelay(
            isPlaying: isRunning && playbackClock.isPlaying && !atEnd,
            isVisible: visible || floatingVisible, mode: visible ? mode : .collapsed,
            position: adjusted, lines: lines, availability: lyrics.availability,
            isLoading: isFetchingLyrics, highlightsWords: preferences.appearance.highlightsWords,
            showsCountdown: visible
        )
        displayScheduler.schedule(after: delay) { [weak self] in
            AppDiagnostics.shared.recordDisplayWakeup()
            self?.onRefresh()
        }
    }

    private func updateFloatingLyricsWindow(
        preferences: AppPreferences,
        nowPlaying: NowPlayingSnapshot,
        isFetchingLyrics: Bool,
        lines: [LyricLine],
        activeIndex: Int?,
        position: TimeInterval,
        status: String?,
        translation: String?,
        reservesTranslationSpace: Bool
    ) -> Bool {
        guard preferences.showsFloatingLyricsWindow else {
            floatingLyricsWindow.hide()
            return false
        }

        let text: String
        var translatedLine: String?
        var highlightedPrefix: String?
        if nowPlaying.availability != .ready {
            text = L10n.t(nowPlaying.availability == .error ? "player.status.error" : "track.not_playing")
        } else if isFetchingLyrics {
            text = L10n.t("status.loading_lyrics")
        } else if let index = activeIndex,
                  !lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = lines[index].text
            translatedLine = translation
            if preferences.appearance.highlightsWords, lines[index].hasWordTiming {
                highlightedPrefix = lines[index].highlightedPrefix(at: position)
            }
        } else if !lines.isEmpty {
            text = L10n.t("lyrics.interlude_short")
        } else {
            text = status ?? L10n.t("status.not_found")
        }

        return floatingLyricsWindow.update(
            savedPosition: preferences.floatingLyricsWindowPosition,
            savedSize: preferences.floatingLyricsWindowSize,
            hideInFullscreen: preferences.hideInFullscreen,
            content: FloatingLyricsContent(
                text: text, translation: translatedLine, preferences: preferences,
                previewTranslation: reservesTranslationSpace,
                highlightedPrefix: highlightedPrefix
            ),
            screenThemes: preferences.screenThemes
        )
    }

    private func statusMessage(for snap: NowPlayingSnapshot, lyrics: LyricsSnapshot) -> String? {
        guard snap.availability == .ready else { return nil }

        switch lyrics.availability {
        case .synced:
            return nil
        case .plain:
            // Plain lines are estimated onto a timeline and shown as normal lyrics.
            return nil
        case .instrumental:
            return L10n.t("status.instrumental")
        case .notFound:
            return L10n.t("status.not_found")
        case .error:
            return L10n.t("status.fetch_failed")
        case .skipped:
            return nil
        }
    }
}
