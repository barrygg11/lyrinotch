import SwiftUI
import LyrinotchCore

/// Manual provider-aware search — pick a better lyrics match for the current track.
struct LyricsSearchView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var queryIsFocused: Bool

    var body: some View {
        @Bindable var search = model.lyricsSearch
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("search.title"))
                .font(.title2.weight(.semibold))

            Text(L10n.t("search.help"))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField(L10n.t("search.placeholder"), text: $search.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($queryIsFocused)
                    .onSubmit { submitSearch() }
                Button(L10n.t("search.button")) { submitSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmitSearch)
            }

            filterControls

            if let error = search.error, !error.isEmpty, search.resultsState != .failed {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if search.visibleHits.isEmpty {
                emptyResults
            } else {
                resultsAndPreview
            }

            HStack {
                Button(L10n.t("search.use_automatic")) {
                    model.useAutomaticLyrics()
                    dismiss()
                }
                .disabled(search.targetTrackKey == nil)
                Spacer()
                Button(L10n.t("search.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("search.apply")) {
                    if let hit = search.selectedHit, model.applyLyricsSearchHit(hit) {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(search.selectedHit == nil || search.isSearching || search.targetTrackKey == nil)
            }
        }
        .padding(16)
        .frame(width: 800, height: 620)
        .onAppear { model.prepareLyricsSearch() }
        .onDisappear {
            model.stopLyricsSearch()
            UtilityWindowActivation.restoreAccessoryModeIfNeeded()
        }
    }

    private var filterControls: some View {
        @Bindable var search = model.lyricsSearch
        return VStack(spacing: 8) {
            HStack {
                Toggle(L10n.t("search.synced_only"), isOn: $search.syncedOnly)
                    .toggleStyle(.checkbox)
                Spacer()
                if !search.hits.isEmpty {
                    Text(L10n.t("search.results_count", search.visibleHits.count, search.hits.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if search.hasFilters {
                    Button(L10n.t("search.clear_filters")) { search.clearFilters() }
                        .controlSize(.small)
                }
            }
            HStack(spacing: 16) {
                Picker(L10n.t("search.filter_source"), selection: $search.sourceFilter) {
                    Text(L10n.t("search.all_sources")).tag(Optional<String>.none)
                    ForEach(search.availableSources, id: \.self) { source in
                        Text(source).tag(Optional(source))
                    }
                    if let source = search.sourceFilter, !search.availableSources.contains(source) {
                        Text(source).tag(Optional(source))
                    }
                }
                Picker(L10n.t("search.sort_order"), selection: $search.sortOrder) {
                    ForEach(LyricsSearchSortOrder.allCases, id: \.self) { order in
                        Text(L10n.t(order.titleKey)).tag(order)
                    }
                }
            }
        }
        .disabled(search.isSearching)
    }

    private var resultsAndPreview: some View {
        @Bindable var search = model.lyricsSearch
        return HStack(alignment: .top, spacing: 0) {
            List(search.visibleHits, selection: $search.selectedHitID) { hit in
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.trackName)
                        .font(.body.weight(.medium))
                    Text(hit.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .tag(hit.id)
            }
            .frame(width: 290)
            .accessibilityLabel(L10n.t("search.results"))
            Divider()
            if let hit = search.selectedHit {
                LyricsSearchPreviewView(hit: hit, trackDuration: model.nowPlaying.track.duration)
                    .id(hit.id)
                    .padding(.leading, 16)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "text.alignleft")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text(L10n.t("search.preview_hint"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var emptyResults: some View {
        let search = model.lyricsSearch
        return VStack(spacing: 12) {
            if search.isSearching {
                ProgressView()
                Text(L10n.t("status.loading_lyrics"))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: search.resultsState == .failed ? "wifi.exclamationmark" : "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(.tertiary)
                Text(L10n.t(emptyTitleKey)).font(.headline)
                Text(emptyDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                HStack {
                    switch search.resultsState {
                    case .noMatchingFilters:
                        Button(L10n.t("search.clear_filters")) { search.clearFilters() }
                    case .noResults:
                        Button(L10n.t("search.adjust_query")) { queryIsFocused = true }
                    case .failed:
                        Button(L10n.t("search.retry")) { submitSearch() }
                            .disabled(!canSubmitSearch)
                        Button(L10n.t("search.adjust_query")) { queryIsFocused = true }
                    case .notStarted where search.targetTrackKey != nil:
                        Button(L10n.t("search.button")) { submitSearch() }
                            .disabled(!canSubmitSearch)
                    default:
                        EmptyView()
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitleKey: String {
        guard model.lyricsSearch.targetTrackKey != nil else { return "search.no_current_track" }
        switch model.lyricsSearch.resultsState {
        case .noResults: return "search.no_results"
        case .noMatchingFilters: return "search.no_filtered_results"
        case .failed: return "search.failed_title"
        default: return "search.not_started"
        }
    }

    private var emptyDetail: String {
        guard model.lyricsSearch.targetTrackKey != nil else { return L10n.t("lyrics.guide.no_track") }
        switch model.lyricsSearch.resultsState {
        case .noResults: return L10n.t("search.no_results_help")
        case .noMatchingFilters: return L10n.t("search.no_filtered_help")
        case .failed: return model.lyricsSearch.error ?? ""
        default: return L10n.t("search.not_started_help")
        }
    }

    private var canSubmitSearch: Bool {
        let search = model.lyricsSearch
        return !search.isSearching && search.targetTrackKey != nil
            && search.query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    private func submitSearch() {
        guard canSubmitSearch else { return }
        model.runLyricsSearch()
    }
}

/// Uses the search result's existing snapshot: previewing makes no network
/// request and cannot pin lyrics, reset an offset, or start calibration.
struct LyricsSearchPreviewView: View {
    let hit: LyricsSearchHit
    let trackDuration: TimeInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(hit.trackName).font(.title3.weight(.semibold)).textSelection(.enabled)
            Text(hit.subtitle).font(.caption).foregroundStyle(.secondary)
            Text(L10n.t(previewKindKey))
                .font(.caption.weight(.medium))
            if let delta = durationDifference {
                Text(L10n.t("search.duration_difference", delta))
                    .font(.caption)
                    .foregroundStyle(abs(delta) > 5 ? Color.orange : Color.secondary)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if hit.snapshot.availability == .synced, !hit.snapshot.lines.isEmpty {
                        ForEach(Array(hit.snapshot.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 12) {
                                Text(line.timeString)
                                    .monospacedDigit()
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .leading)
                                Text(line.text.isEmpty ? "—" : line.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    } else if !hit.snapshot.plainLines.isEmpty {
                        ForEach(Array(hit.snapshot.plainLines.enumerated()), id: \.offset) { _, text in
                            Text(text.isEmpty ? " " : text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text(L10n.t("search.preview_empty")).foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var durationDifference: Double? {
        guard let current = trackDuration.flatMap(LyricsInputLimits.validDuration),
              let candidate = hit.duration.flatMap(LyricsInputLimits.validDuration)
        else { return nil }
        return candidate - current
    }

    private var previewKindKey: String {
        switch hit.snapshot.availability {
        case .synced: return "search.timed"
        case .instrumental: return "lyrics.instrumental"
        default: return "search.untimed"
        }
    }
}
