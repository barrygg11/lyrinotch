import Foundation
import Observation
import LyrinotchCore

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

/// Owns manual-search form state, local filters, cancellation, and stale-query protection.
@MainActor
@Observable
final class LyricsSearchState {
    var query = ""
    var hits: [LyricsSearchHit] = [] {
        didSet { clearHiddenSelection() }
    }
    var syncedOnly = false {
        didSet { clearHiddenSelection() }
    }
    var sourceFilter: String? {
        didSet { clearHiddenSelection() }
    }
    var sortOrder = LyricsSearchSortOrder.providerOrder
    var selectedHitID: String? {
        didSet { clearHiddenSelection() }
    }
    var selectedHit: LyricsSearchHit? {
        visibleHits.first { $0.id == selectedHitID }
    }
    var isSearching = false
    var error: String?
    private(set) var targetTrackKey: String?
    private(set) var targetDuration: TimeInterval?
    private(set) var isActive = false
    private var hasCompletedSearch = false
    private var searchFailed = false
    private var task: Task<Void, Never>?
    private var requestGeneration = 0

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

    func prepare(for track: Track?, trackKey: String?) {
        stop(resetPresentation: false)
        isActive = true
        targetTrackKey = trackKey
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
        targetDuration = LyricsInputLimits.validDuration(track?.duration)
        guard targetTrackKey != trackKey else { return }
        stop(resetPresentation: false)
        isActive = true
        targetTrackKey = trackKey
        query = track.map { "\($0.artist) \($0.name)" } ?? ""
        hits = []
        selectedHitID = nil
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
                hits = results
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

    private func stop(resetPresentation: Bool) {
        requestGeneration &+= 1
        task?.cancel()
        task = nil
        isSearching = false
        hasCompletedSearch = false
        searchFailed = false
        if resetPresentation {
            isActive = false
            targetTrackKey = nil
            targetDuration = nil
            hits = []
            selectedHitID = nil
            error = nil
        }
    }
}
