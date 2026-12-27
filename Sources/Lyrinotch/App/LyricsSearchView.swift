import SwiftUI
import LyrinotchCore

/// Manual provider-aware search — pick a better lyrics match for the current track.
@MainActor
struct LyricsSearchView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var queryIsFocused: Bool

    var body: some View {
        @Bindable var search = model.lyricsSearch
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.menuTrackTitle).font(.headline).lineLimit(1)
                    if search.targetTrackKey != nil {
                        Text(model.isFetchingLyrics ? L10n.t("status.loading_lyrics") : model.menuLyricsLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let version = search.previousVersion {
                    Button {
                        if model.restorePreviousLyrics() { dismiss() }
                    } label: {
                        Label(restoreTitle(version), systemImage: "arrow.uturn.backward")
                    }
                    .help(L10n.t("search.restore_help"))
                    .disabled(model.isFetchingLyrics || model.isImportingLocalLRC)
                }
            }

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
                    if model.useAutomaticLyrics() { dismiss() }
                }
                .disabled(search.targetTrackKey == nil || model.isImportingLocalLRC || model.isFetchingLyrics)
                Spacer()
                if model.lyrics.source == TapSyncProject.outputSource {
                    Text(L10n.t("search.backup_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(L10n.t("search.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("search.apply")) {
                    if let hit = search.selectedHit, model.applyLyricsSearchHit(hit) {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(search.selectedHit == nil || search.isSearching || search.targetTrackKey == nil
                          || model.isImportingLocalLRC || model.isFetchingLyrics)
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

    private func restoreTitle(_ version: LyricsHistoryStore.Version) -> String {
        if let count = version.project?.anchors.count, count > 0 {
            return L10n.t("search.restore_taps", count)
        }
        return L10n.t("search.restore")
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
                    if !hit.artistName.isEmpty {
                        Text(hit.artistName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(L10n.t(hit.previewKindKey))
                        .font(.caption.weight(.medium))
                    HStack(spacing: 8) {
                        Text(hit.sourceLabel).foregroundStyle(.secondary)
                        if hit.isCurrentVersion(of: model.lyrics) {
                            Label(L10n.t("search.current"), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.tint)
                        }
                    }
                    .font(.caption)
                    if search.recommendationID == hit.id {
                        Label(L10n.t("search.recommended"), systemImage: "star.fill")
                            .font(.caption.weight(.medium))
                            .help(L10n.t("search.recommended_help"))
                    }
                    if let delta = hit.durationDifference(from: model.nowPlaying.track.duration) {
                        Text(L10n.t("search.duration_difference", delta))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .tag(hit.id)
            }
            .frame(width: 290)
            .accessibilityLabel(L10n.t("search.results"))
            Divider()
            if let hit = search.selectedHit {
                LyricsSearchPreviewView(
                    hit: hit,
                    trackDuration: model.nowPlaying.track.duration,
                    timeline: search.previewTimeline,
                    playbackClock: model.lyricsSearchPreviewClock,
                    followsPlayback: Binding(
                        get: { search.followsPlayback },
                        set: { search.setFollowsPlayback($0) }
                    )
                )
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
@MainActor
struct LyricsSearchPreviewView: View {
    let hit: LyricsSearchHit
    let trackDuration: TimeInterval?
    var timeline: LyricsSearchPreviewTimeline? = nil
    var playbackClock: PlaybackClock? = nil
    var followsPlayback: Binding<Bool> = .constant(false)
    @State private var step: LyricsSearchPreviewTimeline.Step? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var followingClock: PlaybackClock? {
        guard timeline != nil, followsPlayback.wrappedValue else { return nil }
        return playbackClock
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(hit.trackName).font(.title3.weight(.semibold)).textSelection(.enabled)
            Text([hit.artistName, hit.albumName ?? ""].filter { !$0.isEmpty }.joined(separator: " / "))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(hit.sourceLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Text(L10n.t(hit.previewKindKey))
                    .font(.caption.weight(.medium))
                Spacer()
                if timeline != nil, playbackClock != nil {
                    Toggle(L10n.t("search.follow_playback"), isOn: followsPlayback)
                        .toggleStyle(.checkbox)
                        .help(L10n.t("search.follow_playback_help"))
                }
            }
            if durationDifference != nil || followingClock != nil {
                HStack {
                    if let delta = durationDifference {
                        Text(L10n.t("search.duration_difference", delta))
                            .foregroundStyle(abs(delta) > 5 ? Color.orange : Color.secondary)
                    }
                    Spacer()
                    if let clock = followingClock {
                        Label(L10n.t(clock.isPlaying ? "playback.playing" : "playback.paused"),
                              systemImage: clock.isPlaying ? "play.fill" : "pause.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            Divider()
            lyricsBody
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var lyricsBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if hit.snapshot.availability == .synced, !hit.snapshot.lines.isEmpty {
                        ForEach(hit.snapshot.lines.indices, id: \.self) { index in
                            timedRow(hit.snapshot.lines[index], active: followingClock != nil && step?.activeIndex == index)
                                .id(index)
                        }
                    } else if !hit.snapshot.plainLines.isEmpty {
                        ForEach(hit.snapshot.plainLines.indices, id: \.self) { index in
                            let text = hit.snapshot.plainLines[index]
                            Text(text.isEmpty ? " " : text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                        }
                    } else {
                        Text(L10n.t("search.preview_empty")).foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: followingClock) { await follow(followingClock) }
            .onChange(of: step?.scrollTarget) { previous, target in
                guard let target, followingClock != nil else { return }
                if let previous, target == previous + 1, !reduceMotion {
                    withAnimation(.easeInOut(duration: 0.18)) { proxy.scrollTo(target, anchor: .center) }
                } else {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
    }

    private func timedRow(_ line: LyricLine, active: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(line.timeString)
                .font(.caption.monospacedDigit())
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 44, alignment: .leading)
            Text(line.text.isEmpty ? "—" : line.text)
                .fontWeight(active ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(active ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// New clock samples (pause, resume, seek) replace this task. Between
    /// samples only wake at a lyric boundary, never on a repeating timer.
    private func follow(_ clock: PlaybackClock?) async {
        guard let clock, let timeline else {
            step = nil
            return
        }
        while !Task.isCancelled {
            let next = timeline.step(for: clock)
            if step == nil || step?.activeIndex != next.activeIndex { step = next }
            guard let delay = next.nextDelay else { return }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
        }
    }

    var durationDifference: Double? {
        hit.durationDifference(from: trackDuration)
    }
}

private extension LyricsSearchHit {
    func durationDifference(from trackDuration: Double?) -> Double? {
        guard let current = trackDuration.flatMap(LyricsInputLimits.validDuration),
              let candidate = duration.flatMap(LyricsInputLimits.validDuration)
        else { return nil }
        return candidate - current
    }

    var previewKindKey: String {
        switch snapshot.availability {
        case .synced: return snapshot.hasWordTiming ? "search.timed_words" : "search.timed"
        case .instrumental: return "lyrics.instrumental"
        default: return "search.untimed"
        }
    }
}
