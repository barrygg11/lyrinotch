import LyrinotchCore

/// Chooses only recovery actions that can run for the current player/lyrics state.
struct LyricsRecoveryGuidance {
    typealias Action = LyricsRecoveryAction

    let actions: [Action]
    let hintKey: String?
    let allowsAdvancedTools: Bool

    init(
        playerAvailability: NowPlayingAvailability,
        isLoading: Bool,
        lyricsAvailability: LyricsAvailability,
        canStartTapSync: Bool
    ) {
        guard playerAvailability == .ready else {
            actions = []
            hintKey = playerAvailability == .error ? "lyrics.guide.player_error" : "lyrics.guide.no_track"
            allowsAdvancedTools = false
            return
        }
        guard !isLoading else {
            actions = []
            hintKey = nil
            allowsAdvancedTools = false
            return
        }
        allowsAdvancedTools = true
        switch lyricsAvailability {
        case .error:
            actions = [.retry, .search, .importLRC]
            hintKey = "lyrics.guide.missing"
        case .notFound, .skipped:
            actions = [.search, .retry, .importLRC]
            hintKey = "lyrics.guide.missing"
        case .plain where canStartTapSync:
            actions = [.tapSync, .search]
            hintKey = "lyrics.guide.plain"
        case .plain:
            actions = [.search, .retry, .importLRC]
            hintKey = "lyrics.guide.missing"
        case .synced, .instrumental:
            actions = [.search]
            hintKey = nil
        }
    }
}
