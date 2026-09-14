import SwiftUI
import LyrinotchCore

/// Manual provider-aware search — pick a better lyrics match for the current track.
struct LyricsSearchView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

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
                    .onSubmit { model.runLyricsSearch() }
                Button(L10n.t("search.button")) {
                    model.runLyricsSearch()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(search.isSearching || search.targetTrackKey == nil)
            }

            if search.isSearching {
                HStack {
                    ProgressView()
                    Text(L10n.t("status.loading_lyrics"))
                        .foregroundStyle(.secondary)
                }
            }

            if let err = search.error, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(alignment: .top, spacing: 0) {
                List(search.hits, selection: $search.selectedHitID) { hit in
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
                .disabled(search.isSearching)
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
        .frame(width: 760, height: 560)
        .onAppear { model.prepareLyricsSearch() }
        .onDisappear {
            model.stopLyricsSearch()
            UtilityWindowActivation.restoreAccessoryModeIfNeeded()
        }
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
