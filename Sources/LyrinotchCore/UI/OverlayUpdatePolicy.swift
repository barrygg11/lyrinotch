import Foundation

/// Schedules only visible time-dependent changes. Positions include the lyric
/// offset before clamping so a negative offset cannot make a line appear early.
public enum OverlayUpdatePolicy {
    public static func nextDelay(
        isPlaying: Bool,
        isVisible: Bool,
        mode: IslandMode,
        position: TimeInterval,
        lines: [LyricLine],
        availability: LyricsAvailability,
        isLoading: Bool = false,
        highlightsWords: Bool = true,
        showsCountdown: Bool = true
    ) -> TimeInterval? {
        guard isPlaying, isVisible, position.isFinite else { return nil }
        if mode == .expanded { return 0.05 }
        guard !isLoading, availability == .synced || availability == .plain else { return nil }
        let visiblePosition = max(0, position)
        let next = LyricLine.upperBound(in: lines, at: visiblePosition)
        let nextLine = next < lines.endIndex ? lines[next] : nil
        let active = next > 0 ? next - 1 : nil
        // A final line can still have multiple timed words. Wake only at the
        // next visible change, never on a fixed polling loop while collapsed.
        let nextWord = highlightsWords ? active.flatMap { lines[$0].nextWordTime(after: visiblePosition) } : nil
        let nextChange = min(nextLine?.time ?? .infinity, nextWord ?? .infinity)
        guard nextChange.isFinite else { return nil }
        var delay = nextChange - position
        let hasText = active.map {
            !lines[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        if showsCountdown, !hasText, let upcoming = LyricLine.nextNonEmpty(in: lines, after: visiblePosition) {
            let remaining = upcoming.time - visiblePosition
            // The collapsed interlude label changes at ceil(remaining) boundaries.
            let nextCountdownPosition = upcoming.time - (ceil(remaining) - 1)
            delay = min(delay, nextCountdownPosition - position)
        }
        // Avoid spinning on floating-point rounding at a timestamp boundary.
        return max(0.001, delay)
    }

    /// Position-dependent content visible while collapsed (including gap countdown).
    public static func collapsedTimeKey(
        lines: [LyricLine], position: TimeInterval, availability: LyricsAvailability,
        isPlaying: Bool, isLoading: Bool, highlightsWords: Bool = true
    ) -> String {
        guard !isLoading, availability == .synced || availability == .plain else { return "" }
        let index = LyricLine.activeIndex(in: lines, at: position)
        if let index, !lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if highlightsWords, lines[index].hasWordTiming {
                let next = lines[index].nextWordTime(after: position)
                return "line:\(index)|word:\(next ?? -1)"
            }
            return "line:\(index)"
        }
        guard isPlaying, let next = LyricLine.nextNonEmpty(in: lines, after: position) else {
            return "gap"
        }
        return "gap:\(next.secondsUntil(startingAt: position))"
    }
}
