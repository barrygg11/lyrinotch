import Foundation
import Observation
import LyrinotchCore

extension LyricsSnapshot {
    /// Ignore selection metadata, but distinguish unrelated providers and edits.
    func hasSameLyrics(as other: LyricsSnapshot) -> Bool {
        guard availability == other.availability, source?.lowercased() == other.source?.lowercased(),
              matchedTrack?.providerID == other.matchedTrack?.providerID else { return false }
        return lines == other.lines && plainLines == other.plainLines
    }
}

extension LyricsSearchHit {
    func isCurrentVersion(of current: LyricsSnapshot) -> Bool {
        if let providerID = snapshot.matchedTrack?.providerID, !providerID.isEmpty,
           let source = snapshot.source {
            // The applied version can have timestamps scaled to the track length.
            return source.lowercased() == current.source?.lowercased()
                && providerID == current.matchedTrack?.providerID
                && snapshot.availability == current.availability
        }
        return current.hasSameLyrics(as: snapshot)
    }
}

/// Only surface a recommendation for a strong timed match. Do the expensive
/// metadata matching once when results arrive, independent of the playback clock.
private struct LyricsRecommendation {
    let id: String
    let score: Int
    let distance: Double
    let wordTiming: Bool

    init?(_ hit: LyricsSearchHit, track: Track) {
        guard hit.hasSynced, hit.snapshot.availability == .synced,
              !hit.snapshot.lines.isEmpty,
              let duration = LyricsInputLimits.validDuration(track.duration), duration > 0,
              let candidate = LyricsInputLimits.validDuration(hit.duration), candidate > 0,
              abs(duration - candidate) <= 5 else { return nil }
        // Evaluate the title/artist independently so duration alone cannot
        // promote another recording by a different artist.
        let match = TrackQueryNormalizer.identityConfidence(
            wantArtist: track.artist, wantTitle: track.name,
            gotArtist: hit.artistName, gotTitle: hit.trackName
        )
        guard match >= 88 else { return nil }
        id = hit.id
        score = match
        distance = abs(duration - candidate)
        wordTiming = hit.snapshot.hasWordTiming
    }

    func outranks(_ other: Self) -> Bool {
        if score != other.score { return score > other.score }
        if distance != other.distance { return distance < other.distance }
        return wordTiming && !other.wordTiming
    }
}

enum LyricsSearchSortOrder: String, CaseIterable {
    case providerOrder
    case closestDuration

    var titleKey: String {
        switch self {
        case .providerOrder: return "search.sort_provider"
        case .closestDuration: return "search.sort_duration"
        }
    }
}

enum LyricsSearchResultsState: Equatable {
    case notStarted, searching, results, noResults, noMatchingFilters, failed
}

/// Compare the provider's original timestamps with the player's raw clock.
/// The current song's saved correction belongs to a different lyric timeline.
struct LyricsSearchPreviewTimeline {
    struct Step {
        let activeIndex: Int?
        let nextDelay: TimeInterval?
        var scrollTarget: Int { activeIndex ?? 0 }
    }

    private let lines: [LyricLine]

    init?(_ hit: LyricsSearchHit) {
        guard hit.snapshot.availability == .synced else { return nil }
        var previous: TimeInterval = 0
        var hasLyrics = false
        for line in hit.snapshot.lines {
            guard let time = LyricsInputLimits.validTimestamp(line.time), time >= previous else { return nil }
            previous = time
            if !hasLyrics { hasLyrics = !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        guard hasLyrics else { return nil }
        lines = hit.snapshot.lines
    }

    func step(for clock: PlaybackClock, at date: Date = Date()) -> Step {
        let position = clock.position(at: date)
        guard position.isFinite else { return Step(activeIndex: nil, nextDelay: nil) }
        // Find the first strictly later timestamp. This also handles backward
        // seeks and uses the same last-row rule as the overlay for tied times.
        let lower = LyricLine.upperBound(in: lines, at: position)
        let active = lower == 0 ? nil : lower - 1
        guard clock.isPlaying, clock.sampledAt != .distantPast, lower < lines.count else {
            return Step(activeIndex: active, nextDelay: nil)
        }
        let nextTime = lines[lower].time
        if let duration = clock.duration, duration > 0, nextTime > duration {
            return Step(activeIndex: active, nextDelay: nil)
        }
        return Step(activeIndex: active, nextDelay: max(0.001, nextTime - position))
    }
}

/// Owns manual-search form state, local filters, cancellation, and stale-query protection.
@MainActor
@Observable
final class LyricsSearchState {
    var query = ""
    var previousVersion: LyricsHistoryStore.Version?
    private var targetTrack: Track?
    private var rankedIDs: [String] = []
    private(set) var recommendationID: String?
    var hits: [LyricsSearchHit] = [] {
        didSet {
            followsPlayback = false
            rankMatches()
            clearHiddenSelection()
            updatePreviewTimeline()
        }
    }
    var syncedOnly = false {
        didSet {
            updateRecommendation()
            clearHiddenSelection()
        }
    }
    var sourceFilter: String? {
        didSet {
            updateRecommendation()
            clearHiddenSelection()
        }
    }
    var sortOrder = LyricsSearchSortOrder.providerOrder
    var selectedHitID: String? {
        didSet {
            guard selectedHitID != oldValue else { return }
            clearHiddenSelection()
            updatePreviewTimeline()
        }
    }
    var selectedHit: LyricsSearchHit? {
        visibleHits.first { $0.id == selectedHitID }
    }
    private(set) var previewTimeline: LyricsSearchPreviewTimeline?
    private(set) var followsPlayback = false
    var isSearching = false
    var error: String?
    private(set) var targetTrackKey: String?
    private(set) var targetDuration: TimeInterval?
    private(set) var isActive = false
    private var hasCompletedSearch = false
    private var searchFailed = false
    private var task: Task<Void, Never>?
    private var requestGeneration = 0

    /// Some provider responses omit record IDs and can have identical artist
    /// and title fields. Keep each returned timeline independently selectable.
    private static func uniqueRows(_ results: [LyricsSearchHit]) -> [LyricsSearchHit] {
        var used = Set<String>()
        let reserved = Set(results.map(\.id))
        return results.enumerated().map { index, result in
            guard !used.insert(result.id).inserted else { return result }
            var row = result
            row.id += "#\(index)"
            while reserved.contains(row.id) || !used.insert(row.id).inserted { row.id += "#" }
            return row
        }
    }

    private func rankMatches() {
        guard let targetTrack, !hits.isEmpty else {
            rankedIDs = []
            recommendationID = nil
            return
        }
        rankedIDs = hits.compactMap { LyricsRecommendation($0, track: targetTrack) }
            .sorted { $0.outranks($1) }.map(\.id)
        updateRecommendation()
    }

    private func updateRecommendation() {
        let visible = Set(visibleHits.map(\.id))
        recommendationID = rankedIDs.first { visible.contains($0) }
    }

    /// Filtering and sorting only use the snapshots returned by the last request.
    var visibleHits: [LyricsSearchHit] {
        let filtered = hits.filter {
            (!syncedOnly || $0.hasSynced)
                && (sourceFilter == nil || $0.sourceLabel == sourceFilter)
        }
        guard sortOrder == .closestDuration else { return filtered }
        return filtered.enumerated().sorted { lhs, rhs in
            let left = durationDistance(for: lhs.element)
            let right = durationDistance(for: rhs.element)
            switch (left, right) {
            case let (left?, right?) where left != right: return left < right
            case (.some, .none): return true
            case (.none, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    var availableSources: [String] {
        var seen = Set<String>()
        return hits.map(\.sourceLabel).filter { seen.insert($0).inserted }
    }

    var hasFilters: Bool { syncedOnly || sourceFilter != nil }

    var resultsState: LyricsSearchResultsState {
        if isSearching { return .searching }
        if searchFailed { return .failed }
        if !hits.isEmpty { return visibleHits.isEmpty ? .noMatchingFilters : .results }
        return hasCompletedSearch ? .noResults : .notStarted
    }

    func clearFilters() {
        syncedOnly = false
        sourceFilter = nil
    }

    func setFollowsPlayback(_ enabled: Bool) {
        followsPlayback = enabled && previewTimeline != nil && isActive && !isSearching && targetTrackKey != nil
    }

    func prepare(for track: Track?, trackKey: String?) {
        stop(resetPresentation: false)
        isActive = true
        targetTrackKey = trackKey
        targetTrack = track
        targetDuration = LyricsInputLimits.validDuration(track?.duration)
        query = track.map { "\($0.artist) \($0.name)" } ?? ""
        hits = []
        selectedHitID = nil
        clearFilters()
        sortOrder = .providerOrder
        error = track == nil ? L10n.t("search.no_current_track") : nil
    }

    /// Invalidates visible results when the player changes underneath an open
    /// search window. A result is meaningful only for the track that initiated
    /// the search.
    func trackDidChange(to track: Track?, trackKey: String?) {
        guard isActive else { return }
        let oldDuration = targetDuration
        targetTrack = track
        targetDuration = LyricsInputLimits.validDuration(track?.duration)
        guard targetTrackKey != trackKey else {
            if oldDuration != targetDuration { rankMatches() }
            return
        }
        stop(resetPresentation: false)
        isActive = true
        targetTrackKey = trackKey
        query = track.map { "\($0.artist) \($0.name)" } ?? ""
        hits = []
        selectedHitID = nil
        clearFilters()
        error = track == nil
            ? L10n.t("search.no_current_track")
            : L10n.t("search.track_changed")
    }

    func canApply(to trackKey: String) -> Bool {
        isActive && targetTrackKey == trackKey
    }

    func canApply(_ hit: LyricsSearchHit, to trackKey: String) -> Bool {
        canApply(to: trackKey) && !isSearching && visibleHits.contains(hit)
    }

    func run(using service: LyricsService) {
        run(search: { query in
            try await service.search(query: query)
        })
    }

    func run(
        search: @escaping (String) async throws -> [LyricsSearchHit]
    ) {
        let submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard submitted.count >= 2 else {
            error = L10n.t("search.query_too_short")
            return
        }
        requestGeneration &+= 1
        let generation = requestGeneration
        let submittedTrackKey = targetTrackKey
        isSearching = true
        hasCompletedSearch = false
        searchFailed = false
        error = nil
        hits = []
        selectedHitID = nil
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if requestGeneration == generation {
                    isSearching = false
                    task = nil
                }
            }
            do {
                let results = try await search(submitted)
                guard !Task.isCancelled,
                      requestGeneration == generation,
                      targetTrackKey == submittedTrackKey,
                      query.trimmingCharacters(in: .whitespacesAndNewlines) == submitted
                else { return }
                hits = Self.uniqueRows(results)
                hasCompletedSearch = true
            } catch {
                guard !Task.isCancelled,
                      requestGeneration == generation,
                      targetTrackKey == submittedTrackKey,
                      query.trimmingCharacters(in: .whitespacesAndNewlines) == submitted
                else { return }
                searchFailed = true
                self.error = error.localizedDescription
            }
        }
    }

    func stop() {
        stop(resetPresentation: true)
    }

    private func durationDistance(for hit: LyricsSearchHit) -> TimeInterval? {
        guard let duration = LyricsInputLimits.validDuration(hit.duration) else { return nil }
        // If the player has no duration, keep known candidates in provider order
        // and still place records with missing or invalid durations last.
        return targetDuration.map { abs(duration - $0) } ?? 0
    }

    private func clearHiddenSelection() {
        guard let selectedHitID,
              !visibleHits.contains(where: { $0.id == selectedHitID })
        else { return }
        self.selectedHitID = nil
    }

    private func updatePreviewTimeline() {
        previewTimeline = selectedHit.flatMap(LyricsSearchPreviewTimeline.init)
        if previewTimeline == nil { followsPlayback = false }
    }

    private func stop(resetPresentation: Bool) {
        previousVersion = nil
        requestGeneration &+= 1
        task?.cancel()
        task = nil
        isSearching = false
        hasCompletedSearch = false
        searchFailed = false
        if resetPresentation {
            isActive = false
            targetTrackKey = nil
            targetTrack = nil
            targetDuration = nil
            hits = []
            selectedHitID = nil
            error = nil
        }
    }
}
