import Foundation
import SwiftUI
import UniformTypeIdentifiers
import LyrinotchCore

@MainActor
struct LyricsSettingsTab: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var isAdvancedExpanded = false
    @State private var isCalibrationDetailsExpanded = false
    @State private var isSelectingLocalLRC = false

    var body: some View {
        Form {
            currentTrackSection
            sourceAndContentSections
            automaticTimingSection
            globalTimingSection
            advancedToolsSection
        }
        .formStyle(.grouped)
        .padding()
        .fileImporter(
            isPresented: $isSelectingLocalLRC,
            allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText]
        ) { result in
            switch result {
            case .success(let url): model.importLocalLRC(from: url)
            case .failure(let error): model.reportLocalLRCSelectionError(error)
            }
        }
    }

    private var currentTrackSection: some View {
        Section(L10n.t("section.current_lyrics")) {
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
            }
            if model.isImportingLocalLRC {
                ProgressView(L10n.t("lrc_import.reading"))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("timing.track_scope")).font(.subheadline.weight(.medium))
                Text(LyricTimingFormatter.description(seconds: model.trackLyricOffsetSeconds))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button(L10n.t("button.offset_plus")) { model.nudgeTrackAutoOffset(by: 0.5) }
                    Button(L10n.t("button.offset_minus")) { model.nudgeTrackAutoOffset(by: -0.5) }
                    Button(L10n.t("button.offset_reset")) { model.clearCurrentTrackAutoOffset() }
                        .disabled(model.currentTrackAutoOffsetSeconds == nil)
                }
                .buttonStyle(.bordered)
                .disabled(!hasCurrentTrack)
                if abs(model.globalLyricOffsetSeconds) >= 0.05 {
                    SettingsHelpText(L10n.t("timing.effective", LyricTimingFormatter.description(
                        seconds: model.effectiveLyricOffsetSeconds
                    )))
                }
            }
            if let status = model.lyricsTimelineOperationStatusText, !status.isEmpty {
                SettingsHelpText(status)
            }
        }
    }

    @ViewBuilder
    private var sourceAndContentSections: some View {
        Section(L10n.t("section.lyrics_source")) {
            Picker(L10n.t("picker.lyrics_source"), selection: lyricsSourceBinding) {
                ForEach(LyricsSourcePreference.settingsCases, id: \.self) { preference in
                    Text(L10n.t(preference.displayNameKey)).tag(preference)
                }
            }
            SettingsHelpText(L10n.t("help.lyrics_source"))
        }
        Section(L10n.t("section.lyrics_content")) {
            Toggle(L10n.t("toggle.display_traditional"), isOn: displayTraditionalBinding)
            Toggle(L10n.t("toggle.show_translation"), isOn: showTranslationBinding)
            SettingsHelpText(L10n.t("help.show_translation"))
            if model.preferences.showTranslation {
                Picker(L10n.t("picker.translation_target"), selection: translationTargetBinding) {
                    Text("繁體中文").tag("zh-TW")
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en")
                    Text("日本語").tag("ja")
                }
            }
        }
    }

    private var automaticTimingSection: some View {
        Section(L10n.t("section.lyrics_timing")) {
            Toggle(L10n.t("toggle.auto_calibrate_offset"), isOn: autoCalibrateOffsetBinding)
            SettingsHelpText(L10n.t("help.auto_calibrate_summary"))
            if let status = model.offsetCalibrationStatusText, !status.isEmpty {
                SettingsHelpText(status)
            }
            DisclosureGroup(L10n.t("settings.learn_more"), isExpanded: $isCalibrationDetailsExpanded) {
                SettingsHelpText(L10n.t("help.auto_calibrate_offset"))
            }
        }
    }

    private var globalTimingSection: some View {
        Section(L10n.t("timing.global_scope")) {
            SettingsSliderRow(
                LyricTimingFormatter.description(seconds: model.globalLyricOffsetSeconds),
                value: lyricOffsetBinding, in: -5...5, step: 0.1
            )
            HStack(spacing: 8) {
                Button(L10n.t("button.offset_plus")) { model.nudgeLyricOffset(by: 0.5) }
                Button(L10n.t("button.offset_minus")) { model.nudgeLyricOffset(by: -0.5) }
                Button(L10n.t("button.offset_reset")) { model.resetLyricOffset() }
                    .disabled(abs(model.globalLyricOffsetSeconds) < 0.05)
            }
            .buttonStyle(.bordered)
            SettingsHelpText(L10n.t("help.lyric_offset"))
        }
    }

    private var advancedToolsSection: some View {
        Section {
            DisclosureGroup(L10n.t("lyrics.advanced_tools"), isExpanded: $isAdvancedExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    if recoveryGuidance.allowsAdvancedTools {
                        if !recoveryGuidance.actions.contains(.importLRC) {
                            recoveryButton(.importLRC)
                            SettingsHelpText(L10n.t("help.import_lrc"))
                            Divider()
                        }
                        if !recoveryGuidance.actions.contains(.tapSync) {
                            recoveryButton(.tapSync)
                            SettingsHelpText(L10n.t(model.canStartTapSync ? "help.tap_sync_entry" : "help.tap_sync_unavailable"))
                            Divider()
                        }
                    }
                    Text(L10n.t("section.track_calibration")).font(.subheadline.weight(.medium))
                    Text(offsetBreakdownText)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button(L10n.t("button.align_next_line")) { model.alignOffsetToNextLineNow() }
                        .disabled(!recoveryGuidance.allowsAdvancedTools)
                    Button(L10n.t("button.recalibrate_offset")) { model.recalibrateCurrentTrackOffset() }
                        .disabled(!recoveryGuidance.allowsAdvancedTools)
                    SettingsHelpText(L10n.t("help.manual_track_offset"))
                }
                .buttonStyle(.bordered)
                .padding(.vertical, 6)
            }
        }
    }

    private var recoveryGuidance: LyricsRecoveryGuidance {
        LyricsRecoveryGuidance(
            playerAvailability: model.nowPlaying.availability,
            isLoading: model.isFetchingLyrics,
            lyricsAvailability: model.lyrics.availability,
            canStartTapSync: model.canStartTapSync
        )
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
            set: { model.setAutoCalibrateLyricOffset($0) }
        )
    }

    private var lyricOffsetBinding: Binding<Double> {
        Binding(
            get: { model.preferences.lyricOffsetSeconds },
            set: { model.setLyricOffsetSeconds($0) }
        )
    }
}
