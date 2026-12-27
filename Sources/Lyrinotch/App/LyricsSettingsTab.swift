import Foundation
import SwiftUI
import UniformTypeIdentifiers
import LyrinotchCore

@MainActor
struct LyricsSettingsTab: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.settingsFocus) private var settingsFocus
    @State private var isAdvancedExpanded = false
    @State private var isCalibrationDetailsExpanded = false
    @State private var isSelectingLocalLRC = false
    @State private var importTarget: LocalLRCSelection?
    @State private var timingFeedback: TimingFeedback = .automatic

    private enum TimingFeedback {
        case track, automatic, advanced
    }

    var body: some View {
        SettingsPage(title: L10n.t(SettingsTab.lyrics.titleKey)) {
            currentTrackSection
            sourceAndContentSections
            globalTimingSection
            automaticTimingSection
            advancedToolsSection
        }
        .onChange(of: settingsFocus, initial: true) { _, value in
            if value?.sectionKey == "lyrics.advanced_tools" { isAdvancedExpanded = true }
        }
        .onChange(of: model.nowPlaying.trackIdentity) { _, _ in
            timingFeedback = .automatic
        }
        .fileImporter(
            isPresented: $isSelectingLocalLRC,
            allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText]
        ) { result in
            defer { importTarget = nil }
            switch result {
            case .success(let url): model.importLocalLRC(from: url, for: importTarget)
            case .failure(let error): model.reportLocalLRCSelectionError(error)
            }
        }
    }

    private var currentTrackSection: some View {
        SettingsSection(L10n.t("section.current_lyrics")) {
            Label(model.menuTrackTitle, systemImage: "music.note")
                .font(.headline)
                .lineLimit(2)
            if !hasCurrentTrack {
                SettingsHelpText(model.currentPlayerStatusText)
            } else if model.isFetchingLyrics {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("status.loading_lyrics"))
                }
            } else {
                SettingsHelpText(model.menuLyricsLabel)
            }
            if let hintKey = recoveryGuidance.hintKey {
                SettingsHelpText(L10n.t(hintKey))
            }
            if !recoveryGuidance.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(recoveryGuidance.actions, id: \.self) { action in
                        recoveryButton(action)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(model.isImportingLocalLRC)
            }
            if model.isImportingLocalLRC {
                ProgressView(L10n.t("lrc_import.reading"))
            } else if let status = model.lyricsTimelineOperationStatusText, !status.isEmpty {
                SettingsHelpText(status)
            }

            if canAdjustTrackTiming {
                SettingsRow {
                    Text(L10n.t("timing.track_scope")).font(.subheadline.weight(.medium))
                } control: {
                    Text(LyricTimingFormatter.description(seconds: model.trackLyricOffsetSeconds))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                timingButtons(
                    value: model.trackLyricOffsetSeconds, limit: 6,
                    canReset: model.currentTrackAutoOffsetSeconds != nil,
                    nudge: { seconds in
                        timingFeedback = .track
                        model.nudgeTrackAutoOffset(by: seconds)
                    },
                    reset: {
                        timingFeedback = .track
                        model.clearCurrentTrackAutoOffset()
                    }
                )
                if abs(model.globalLyricOffsetSeconds) >= 0.05 {
                    SettingsHelpText(L10n.t("timing.effective", LyricTimingFormatter.description(
                        seconds: model.effectiveLyricOffsetSeconds
                    )))
                }
                timingStatus(for: .track)
            }
        }
        .id("section.current_lyrics")
    }

    @ViewBuilder
    private var sourceAndContentSections: some View {
        SettingsSection(L10n.t("section.lyrics_source")) {
            SettingsPicker(L10n.t("picker.lyrics_source"), selection: lyricsSourceBinding) {
                ForEach(LyricsSourcePreference.settingsCases, id: \.self) { preference in
                    Text(L10n.t(preference.displayNameKey)).tag(preference)
                }
            }
            SettingsHelpText(L10n.t("help.lyrics_source"))
        }
        .id("section.lyrics_source")
        SettingsSection(L10n.t("section.lyrics_content")) {
            SettingsToggle(L10n.t("toggle.display_traditional"), isOn: displayTraditionalBinding)
            SettingsToggle(L10n.t("toggle.show_translation"), isOn: showTranslationBinding)
            SettingsHelpText(L10n.t("help.show_translation"))
            if model.preferences.showTranslation {
                SettingsToggle(L10n.t("toggle.translate_local_lyrics"), isOn: Binding(
                    get: { model.preferences.allowLocalLyricsTranslation },
                    set: { model.setAllowLocalLyricsTranslation($0) }
                ))
                SettingsHelpText(L10n.t("help.translate_local_lyrics"))
                SettingsPicker(L10n.t("picker.translation_target"), selection: translationTargetBinding) {
                    Text("繁體中文").tag("zh-TW")
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en")
                    Text("日本語").tag("ja")
                }
            }
        }
        .id("section.lyrics_content")
    }

    private var automaticTimingSection: some View {
        SettingsSection(L10n.t("section.lyrics_timing")) {
            SettingsToggle(L10n.t("toggle.auto_calibrate_offset"), isOn: autoCalibrateOffsetBinding)
            SettingsHelpText(L10n.t("help.auto_calibrate_summary"))
            timingStatus(for: .automatic)
            DisclosureGroup(L10n.t("settings.learn_more"), isExpanded: $isCalibrationDetailsExpanded) {
                SettingsHelpText(L10n.t("help.auto_calibrate_offset"))
            }
        }
        .id("section.lyrics_timing")
    }

    private var globalTimingSection: some View {
        SettingsSection(L10n.t("timing.global_scope")) {
            SettingsSliderRow(
                LyricTimingFormatter.description(seconds: model.globalLyricOffsetSeconds),
                value: lyricOffsetBinding, in: -5...5, step: 0.1
            )
            timingButtons(
                value: model.globalLyricOffsetSeconds, limit: 5,
                canReset: abs(model.globalLyricOffsetSeconds) >= 0.05,
                nudge: model.nudgeLyricOffset(by:), reset: model.resetLyricOffset
            )
            SettingsHelpText(L10n.t("help.lyric_offset"))
        }
        .id("timing.global_scope")
    }

    private func timingButtons(
        value: Double, limit: Double, canReset: Bool,
        nudge: @escaping (Double) -> Void, reset: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(L10n.t("button.offset_minus")) { nudge(-0.5) }
                .disabled(value <= -limit)
            Button(L10n.t("button.offset_plus")) { nudge(0.5) }
                .disabled(value >= limit)
            Button(L10n.t("button.offset_reset"), action: reset)
                .disabled(!canReset)
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private func timingStatus(for section: TimingFeedback) -> some View {
        let destination: TimingFeedback = timingFeedback == .advanced && !isAdvancedExpanded ? .track : timingFeedback
        if section == destination, let status = model.offsetCalibrationStatusText, !status.isEmpty {
            SettingsHelpText(status)
        }
    }

    private var advancedToolsSection: some View {
        SettingsSection {
            DisclosureGroup(L10n.t("lyrics.advanced_tools"), isExpanded: $isAdvancedExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.isImportingLocalLRC {
                        SettingsHelpText(L10n.t("lrc_import.reading"))
                    } else if model.isFetchingLyrics {
                        SettingsHelpText(L10n.t("status.loading_lyrics"))
                    } else if recoveryGuidance.allowsAdvancedTools {
                        // Search opens this section directly, even if a shortcut
                        // for the same action is available near the track title.
                        recoveryButton(.importLRC)
                        SettingsHelpText(L10n.t("help.import_lrc"))
                        recoveryButton(.tapSync)
                        SettingsHelpText(L10n.t(model.canStartTapSync ? "help.tap_sync_entry" : "help.tap_sync_unavailable"))
                        if canAdjustTrackTiming {
                            Divider()
                            advancedTimingTools
                        }
                    } else if let hintKey = recoveryGuidance.hintKey {
                        SettingsHelpText(L10n.t(hintKey))
                    }
                }
                .buttonStyle(.bordered)
                .padding(.vertical, 6)
            }
        }
        .id("lyrics.advanced_tools")
    }

    @ViewBuilder
    private var advancedTimingTools: some View {
        Text(L10n.t("section.track_calibration")).font(.subheadline.weight(.medium))
        Text(offsetBreakdownText)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        Button(L10n.t("button.align_next_line")) {
            timingFeedback = .advanced
            model.alignOffsetToNextLineNow()
        }
        if model.lyrics.source != TapSyncProject.outputSource, !model.shouldOfferSyncedLyricsSearch {
            Button(L10n.t("button.recalibrate_offset")) {
                timingFeedback = .advanced
                model.recalibrateCurrentTrackOffset()
            }
            .disabled(!model.tapSyncIsPlaying)
        }
        timingStatus(for: .advanced)
        SettingsHelpText(L10n.t("help.manual_track_offset"))
    }

    private var recoveryGuidance: LyricsRecoveryGuidance {
        model.lyricsRecoveryGuidance
    }

    @ViewBuilder
    private func recoveryButton(_ action: LyricsRecoveryGuidance.Action) -> some View {
        switch action {
        case .search:
            Button {
                openWindow(id: "lyrics-search")
            } label: {
                Label(L10n.t("menu.search_lyrics"), systemImage: "magnifyingglass")
            }
        case .retry:
            Button {
                model.refreshNow()
            } label: {
                Label(L10n.t("lyrics.guide.retry"), systemImage: "arrow.clockwise")
            }
        case .importLRC:
            Button {
                guard let target = model.localLRCSelection else { return }
                importTarget = target
                isSelectingLocalLRC = true
            } label: {
                Label(L10n.t("button.import_lrc"), systemImage: "square.and.arrow.down")
            }
            .disabled(model.isImportingLocalLRC)
        case .tapSync:
            Button {
                openWindow(id: "tap-sync")
            } label: {
                Label(L10n.t("button.tap_sync"), systemImage: "hand.tap")
            }
            .disabled(!model.canStartTapSync)
        }
    }

    private var hasCurrentTrack: Bool {
        model.nowPlaying.availability == .ready
    }

    /// Manual timing works with estimated plain lyrics as well as synced lines.
    /// Check content here without rehashing the timeline on every playback poll.
    var canAdjustTrackTiming: Bool {
        guard hasCurrentTrack, !model.isFetchingLyrics, !model.isImportingLocalLRC else { return false }
        let lyrics = model.lyrics
        switch lyrics.availability {
        case .synced:
            return lyrics.lines.allSatisfy { LyricsInputLimits.validTimestamp($0.time) != nil }
                && lyrics.lines.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .plain:
            if let duration = model.nowPlaying.track.duration, LyricsInputLimits.validDuration(duration) == nil {
                return false
            }
            return lyrics.plainLines.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .instrumental, .notFound, .skipped, .error:
            return false
        }
    }

    private var offsetBreakdownText: String {
        L10n.t(
            "offset_cal.breakdown",
            formattedNumber(model.effectiveLyricOffsetSeconds),
            formattedNumber(model.globalLyricOffsetSeconds),
            formattedNumber(model.trackLyricOffsetSeconds)
        )
    }

    private func formattedNumber(_ value: Double) -> String {
        String(format: "%+.1f", value)
    }

    private var lyricsSourceBinding: Binding<LyricsSourcePreference> {
        Binding(
            get: { model.preferences.lyricsSourcePreference },
            set: { model.setLyricsSourcePreference($0) }
        )
    }

    private var displayTraditionalBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.displayTraditionalChinese },
            set: { model.setDisplayTraditionalChinese($0) }
        )
    }

    private var showTranslationBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.showTranslation },
            set: { model.setShowTranslation($0) }
        )
    }

    private var translationTargetBinding: Binding<String> {
        Binding(
            get: { model.preferences.translationTargetLanguage },
            set: { model.setTranslationTargetLanguage($0) }
        )
    }

    private var autoCalibrateOffsetBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.autoCalibrateLyricOffset },
            set: {
                timingFeedback = .automatic
                model.setAutoCalibrateLyricOffset($0)
            }
        )
    }

    private var lyricOffsetBinding: Binding<Double> {
        Binding(
            get: { model.preferences.lyricOffsetSeconds },
            set: { model.setLyricOffsetSeconds($0) }
        )
    }
}
