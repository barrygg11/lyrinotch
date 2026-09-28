import SwiftUI
import LyrinotchCore

@MainActor
struct GeneralSettingsTab: View {
    @Bindable var model: AppModel
    @State private var confirmsDataClear = false
    @State private var recorder = HotKeyRecordingSession()
    @State private var shortcutErrors: [GlobalHotKeyAction: HotKeyValidationError] = [:]
    private let hotKeyMonitor = GlobalHotKeyMonitor.shared

    var body: some View {
        Form {
            Section(L10n.t("section.language")) {
                Picker(L10n.t("picker.language"), selection: languageBinding) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeDisplayName).tag(language)
                    }
                }
                SettingsHelpText(L10n.t("help.language"))
            }

            Section(L10n.t("section.login")) {
                Toggle(L10n.t("toggle.launch_at_login"), isOn: launchAtLoginBinding)
            }

            Section(L10n.t("section.hotkeys")) {
                Toggle(L10n.t("toggle.hotkeys"), isOn: hotKeyBinding)
                ForEach(GlobalHotKeyAction.allCases) { action in
                    hotKeyRow(action)
                }
                SettingsHelpText(L10n.t("hotkey.record_help"))
                if hotKeyRegistrationFailed {
                    SettingsHelpText(L10n.t("hotkey.help_failure"))
                }
            }

            Section(L10n.t("section.local_data")) {
                Button(L10n.t("button.clear_local_lyrics"), role: .destructive) {
                    confirmsDataClear = true
                }
                SettingsHelpText(L10n.t("help.clear_local_lyrics"), tone: .tertiary)
            }

            UpdateSettingsSection()
        }
        .formStyle(.grouped)
        .padding()
        .onDisappear { recorder.cancel() }
        .onChange(of: model.preferences.hotKeyEnabled) { _, enabled in
            if !enabled { recorder.cancel() }
        }
        .alert(L10n.t("data.clear_title"), isPresented: $confirmsDataClear) {
            Button(L10n.t("button.cancel"), role: .cancel) {}
            Button(L10n.t("button.clear"), role: .destructive) {
                model.clearStoredLyricsAndOffsets()
            }
        } message: {
            Text(L10n.t("data.clear_message"))
        }
    }

    @ViewBuilder
    private func hotKeyRow(_ action: GlobalHotKeyAction) -> some View {
        let shortcut = model.preferences.hotKeyBindings[action]
        let isRecording = recorder.action == action
        let error = isRecording ? recorder.error : shortcutErrors[action]
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.t(action.titleKey))
                Spacer()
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
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 100)
                }
                .accessibilityLabel("\(L10n.t(action.titleKey))：\(L10n.t("hotkey.record"))")
                .help(L10n.t("hotkey.record"))
                .disabled(!model.preferences.hotKeyEnabled)
                Menu {
                    Button(L10n.t("hotkey.reset")) {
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
                .fixedSize()
                .accessibilityLabel("\(L10n.t(action.titleKey))：\(L10n.t("hotkey.options"))")
                .disabled(!model.preferences.hotKeyEnabled)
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

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { LaunchAtLogin.isEnabled },
            set: { model.setLaunchAtLoginEnabled($0) }
        )
    }

    private var hotKeyRegistrationFailed: Bool {
        model.preferences.hotKeyEnabled
            && GlobalHotKeyAction.allCases.contains { hotKeyMonitor.state(for: $0) == .failed }
    }

}
