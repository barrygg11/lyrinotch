import AppKit
import ServiceManagement
import SwiftUI
import LyrinotchCore

@MainActor
struct GeneralSettingsTab: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.settingsFocus) private var settingsFocus
    @State private var showsLocalData = false
    @State private var pendingClear: LocalDataScope?
    @State private var recorder = HotKeyRecordingSession()
    @State private var shortcutErrors: [GlobalHotKeyAction: HotKeyValidationError] = [:]
    private let hotKeyMonitor = GlobalHotKeyMonitor.shared

    var body: some View {
        SettingsPage(title: L10n.t(SettingsTab.general.titleKey)) {
            SettingsSection(L10n.t("section.language")) {
                SettingsPicker(L10n.t("picker.language"), selection: languageBinding) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeDisplayName).tag(language)
                    }
                }
                SettingsHelpText(L10n.t("help.language"))
            }
            .id("section.language")

            loginSection
                .id("section.login")

            SettingsSection(L10n.t("section.hotkeys")) {
                SettingsToggle(L10n.t("toggle.hotkeys"), isOn: hotKeyBinding)
                ForEach(GlobalHotKeyAction.allCases) { action in
                    hotKeyRow(action)
                }
                SettingsHelpText(L10n.t("hotkey.record_help"))
                if hotKeyRegistrationFailed {
                    SettingsHelpText(L10n.t("hotkey.help_failure"))
                }
            }
            .id("section.hotkeys")

            UpdateSettingsSection()
                .id("section.updates")

            localDataSection
                .id("section.local_data")
        }
        .onChange(of: settingsFocus, initial: true) { _, focus in
            if focus?.sectionKey == "section.local_data" { showsLocalData = true }
        }
        .onDisappear { recorder.cancel() }
        .onChange(of: model.preferences.hotKeyEnabled) { _, enabled in
            if !enabled { recorder.cancel() }
        }
    }

    private var loginSection: some View {
        let status = LaunchAtLogin.status
        let statusText = model.launchAtLoginStatusText
        return SettingsSection(L10n.t("section.login")) {
            SettingsToggle(L10n.t("toggle.launch_at_login"), isOn: Binding(
                get: { status == .enabled },
                set: { model.setLaunchAtLoginEnabled($0) }
            ))
            .disabled(status != .enabled && status != .disabled)
            switch status {
            case .requiresApproval:
                SettingsHelpText(statusText)
                Button(L10n.t("login.open_settings")) {
                    SMAppService.openSystemSettingsLoginItems()
                }
            case .notAvailable:
                SettingsHelpText(statusText)
            case .enabled, .disabled:
                EmptyView()
            }
        }
        .onAppear { model.refreshLaunchAtLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLaunchAtLoginStatus()
        }
    }

    private var localDataSection: some View {
        SettingsSection {
            DisclosureGroup(isExpanded: $showsLocalData) {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsHelpText(L10n.t("data.clear_help"))
                    ForEach(LocalDataScope.allCases, id: \.self) { scope in
                        if scope == .all { Divider() }
                        SettingsRow {
                            Text(scope.label)
                        } control: {
                            Button(L10n.t("data.clear_button"), role: .destructive) {
                                pendingClear = scope
                            }
                            .accessibilityLabel("\(L10n.t("button.clear")) \(scope.label)")
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                Label(L10n.t("section.local_data"), systemImage: "internaldrive")
                    .font(SettingsTheme.section)
            }
        }
        .alert(
            L10n.t("data.clear_scope_title", pendingClear?.label ?? ""),
            isPresented: Binding(
                get: { pendingClear != nil },
                set: { if !$0 { pendingClear = nil } }
            ),
            presenting: pendingClear
        ) { scope in
            Button(L10n.t("button.cancel"), role: .cancel) {}
            Button(L10n.t("button.clear"), role: .destructive) {
                switch scope {
                case .caches: model.clearLyricsCaches()
                case .offsets: model.clearStoredTrackOffsets()
                case .manual: model.clearStoredManualLyrics()
                case .all: model.clearStoredLyricsAndOffsets()
                }
            }
        } message: { scope in
            Text(scope.message)
        }
    }

    private enum LocalDataScope: String, CaseIterable {
        case caches, offsets, manual, all

        var label: String { L10n.t("data.\(rawValue).label") }
        var message: String { L10n.t("data.\(rawValue).message") }
    }

    @ViewBuilder
    private func hotKeyRow(_ action: GlobalHotKeyAction) -> some View {
        let shortcut = model.preferences.hotKeyBindings[action]
        let isRecording = recorder.action == action
        let error = isRecording ? recorder.error : shortcutErrors[action]
        VStack(alignment: .leading, spacing: 5) {
            SettingsRow {
                Text(L10n.t(action.titleKey))
            } control: {
                HStack(spacing: 8) {
                    Button {
                        shortcutErrors[action] = nil
                        if isRecording {
                            recorder.cancel()
                        } else {
                            recorder.begin(action: action, onAccept: { model.setHotKeyShortcut($0, for: action) }, onEnd: {
                                model.refreshHotKeyStatus()
                            })
                        }
                    } label: {
                        Text(isRecording ? L10n.t("hotkey.recording") : shortcut?.displayString ?? L10n.t("hotkey.disabled"))
                            .font(SettingsTheme.shortcut)
                            .frame(minWidth: 100)
                    }
                    .accessibilityLabel("\(L10n.t(action.titleKey))：\(L10n.t("hotkey.record"))")
                    .help(L10n.t("hotkey.record"))
                    .disabled(!model.preferences.hotKeyEnabled)
                    Menu {
                        Button(HotKeyBindings.default[action] == nil
                               ? L10n.t("hotkey.use_preset", action.shortcut)
                               : L10n.t("hotkey.reset")) {
                            recorder.cancel()
                            shortcutErrors[action] = model.resetHotKeyShortcut(for: action)
                        }
                        Button(L10n.t("hotkey.disable")) {
                            recorder.cancel()
                            shortcutErrors[action] = model.setHotKeyShortcut(nil, for: action)
                        }
                        .disabled(shortcut == nil)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .tint(SettingsTheme.secondary(colorScheme))
                    .fixedSize()
                    .accessibilityLabel("\(L10n.t(action.titleKey))：\(L10n.t("hotkey.options"))")
                    .disabled(!model.preferences.hotKeyEnabled)
                }
            }
            if let error {
                SettingsHelpText(errorText(error), tone: .error)
            }
            if isRecording {
                HStack {
                    SettingsHelpText(L10n.t("hotkey.record_cancel_help"))
                    Spacer()
                    Button(L10n.t("button.cancel")) { recorder.cancel() }
                        .controlSize(.small)
                }
            } else if error == nil && model.preferences.hotKeyEnabled {
                switch hotKeyMonitor.state(for: action) {
                case .failed:
                    SettingsHelpText(L10n.t("hotkey.registration_failed"), tone: .error)
                case .invalid:
                    if let shortcut, let issue = model.preferences.hotKeyBindings.validationError(for: shortcut, action: action) {
                        SettingsHelpText(errorText(issue), tone: .error)
                    }
                default:
                    EmptyView()
                }
            }
        }
    }

    private func errorText(_ error: HotKeyValidationError) -> String {
        if case .duplicate(let action) = error {
            return L10n.t(error.messageKey, L10n.t(action.titleKey))
        }
        return L10n.t(error.messageKey)
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { model.preferredLanguage },
            set: { model.setPreferredLanguage($0) }
        )
    }

    private var hotKeyBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.hotKeyEnabled },
            set: { model.setHotKeyEnabled($0) }
        )
    }

    private var hotKeyRegistrationFailed: Bool {
        model.preferences.hotKeyEnabled
            && GlobalHotKeyAction.allCases.contains { hotKeyMonitor.state(for: $0) == .failed }
    }

}
