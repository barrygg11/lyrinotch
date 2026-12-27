import LyrinotchCore

@MainActor
extension AppModel {
    var currentPlayerStatusText: String {
        let status: String
        switch nowPlaying.availability {
        case .ready:
            status = L10n.t(nowPlaying.track.isPlaying ? "playback.playing" : "playback.paused")
        case .playerNotRunning:
            return L10n.t("player.status.not_running")
        case .noTrack:
            status = L10n.t("track.not_playing")
        case .error:
            status = L10n.t("player.status.error")
        }
        guard let source = nowPlaying.source else { return status }
        return "\(source.displayName) · \(status)"
    }

    var menuBarPlaybackStatus: String {
        let status = L10n.t(nowPlaying.track.isPlaying ? "playback.playing" : "playback.paused")
        guard let source = nowPlaying.source else { return status }
        return L10n.t("menu.playback_source", source.displayName, status)
    }

    var menuTrackTitle: String {
        switch nowPlaying.availability {
        case .ready:
            return nowPlaying.track.displayTitle
        case .playerNotRunning, .noTrack:
            return L10n.t("track.not_playing")
        case .error:
            return nowPlaying.detail ?? L10n.t("track.not_playing")
        }
    }

    var menuPlaybackGlyph: String {
        guard nowPlaying.availability == .ready else { return "○" }
        return nowPlaying.track.isPlaying ? "▶" : "⏸"
    }

    var menuLyricsLabel: String {
        menuLyricsDetails.reduce(lyricsStatus) { L10n.t("lyrics.source_append", $0, $1) }
    }

    var menuBarLyricsStatus: String {
        guard nowPlaying.availability == .ready else { return "" }
        if isFetchingLyrics { return L10n.t("status.loading_lyrics") }
        guard lyrics.availability != .skipped else { return "" }
        return ([lyricsStatus] + menuLyricsDetails).joined(separator: "\n")
    }

    private var lyricsStatus: String {
        switch lyrics.availability {
        case .synced: L10n.t(lyrics.hasWordTiming ? "lyrics.synced_words" : "lyrics.synced", lyrics.lines.count)
        case .plain: L10n.t("lyrics.plain", lyrics.plainLines.count)
        case .instrumental: L10n.t("lyrics.instrumental")
        case .notFound: L10n.t("lyrics.not_found")
        case .error: L10n.t("lyrics.error", lyrics.detail ?? "")
        case .skipped: L10n.t("lyrics.skipped")
        }
    }

    private var menuLyricsDetails: [String] {
        [
            menuLyricsSourceLabel,
            lyrics.selectionReason.map { L10n.t($0.displayNameKey) },
            currentTapSyncCoverageText
        ].compactMap { $0 }
    }

    var menuLyricsSourceLabel: String? {
        switch lyrics.source?.lowercased() {
        case "lrclib": return L10n.t("lyrics_source.lrclib")
        case "apple-music": return L10n.t("lyrics_source.apple_music")
        case "netease": return L10n.t("lyrics_source.netease")
        case "lyrics.ovh": return L10n.t("lyrics_source.lyrics_ovh")
        case "local-lrc": return L10n.t("lyrics_source.local_lrc")
        case "manual-tap": return L10n.t("lyrics_source.manual_tap")
        default: return nil
        }
    }

    var launchAtLoginIsOn: Bool { LaunchAtLogin.isEnabled }
}
