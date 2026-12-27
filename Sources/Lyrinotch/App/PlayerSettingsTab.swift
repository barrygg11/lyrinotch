import SwiftUI
import LyrinotchCore

@MainActor
struct PlayerSettingsTab: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(title: L10n.t(SettingsTab.players.titleKey)) {
            SettingsSection(L10n.t("player.status.current")) {
                Label(model.currentPlayerStatusText, systemImage: "music.note")
                if model.nowPlaying.availability == .ready {
                    Text(model.menuTrackTitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .id("player.status.current")

            SettingsSection(L10n.t("player.preference.section")) {
                SettingsPicker(
                    L10n.t("player.preference.label"),
                    selection: Binding(
                        get: { model.preferences.playerSelectionPreference },
                        set: { model.setPlayerSelectionPreference($0) }
                    )
                ) {
                    ForEach(PlayerSelectionPreference.allCases) { preference in
                        Text(L10n.t(preference.displayNameKey)).tag(preference)
                    }
                }
                SettingsHelpText(L10n.t("player.preference.help"))
            }
            .id("player.preference.section")

            AutomationPermissionsSection(errorMessage: playerErrorMessage)
        }
    }

    private var playerErrorMessage: String? {
        if let warning = model.playbackWarning { return warning }
        guard model.nowPlaying.availability == .error else { return nil }
        return model.nowPlaying.detail ?? model.lastError
    }
}
