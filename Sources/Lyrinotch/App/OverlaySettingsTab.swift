import AppKit
import SwiftUI
import LyrinotchCore

/// Picker selection identity for connected displays — keyed by display ID only so
/// legacy or mismatched stored display names never desync the live control.
enum ScreenPickerSelection: Hashable {
    case mouseCursor
    case specific(displayID: UInt32)
    case mainDisplay
    case preferNotched

    init(_ placement: ScreenPlacement) {
        switch placement {
        case .mouseCursor:
            self = .mouseCursor
        case .specific(let id, _):
            self = .specific(displayID: id)
        case .mainDisplay:
            self = .mainDisplay
        case .preferNotched:
            self = .preferNotched
        }
    }
}

/// A fixed display has a separate device picker. Every mode remains selectable
/// after changing modes or disconnecting a display.
enum ScreenModeSelection: Hashable, CaseIterable {
    case mainDisplay, preferNotched, mouseCursor, fixed

    var titleKey: String {
        switch self {
        case .mainDisplay: "screen.follow_main"
        case .preferNotched: "screen.notched"
        case .mouseCursor: "screen.mouse"
        case .fixed: "screen.fixed"
        }
    }

    init(_ placement: ScreenPlacement) {
        switch placement {
        case .mainDisplay: self = .mainDisplay
        case .mouseCursor: self = .mouseCursor
        case .specific: self = .fixed
        case .preferNotched: self = .preferNotched
        }
    }
}

@MainActor
struct OverlaySettingsTab: View {
    @Bindable var model: AppModel
    @Environment(\.settingsFocus) private var settingsFocus
    @State private var connectedScreens: [NSScreen] = NSScreen.screens
    @State private var macModelName: String?
    @State private var targetDisplayID: UInt32?
    @State private var resolutionReason: ScreenSelector.ResolutionReason = .none
    @State private var mouseMonitor: MouseEventMonitor?
    @State private var isAdvancedLayoutExpanded = false

    var body: some View {
        SettingsPage(title: L10n.t(SettingsTab.overlay.titleKey)) {
            SettingsSection(L10n.t("section.screen")) {
                SettingsToggle(L10n.t("toggle.show_overlay"), isOn: overlayVisibleBinding)

                SettingsPicker(L10n.t("picker.screen_mode"), selection: screenModeBinding) {
                    ForEach(ScreenModeSelection.allCases, id: \.self) { mode in
                        Text(L10n.t(mode.titleKey))
                            .tag(mode)
                            .disabled(mode == .fixed && connectedScreens.isEmpty && screenModeBinding.wrappedValue != .fixed)
                    }
                }

                if case .specific = model.preferences.screenPlacement {
                    SettingsPicker(L10n.t("picker.screen"), selection: screenPlacementBinding) {
                        ForEach(connectedScreens, id: \.lyrinotchDisplayID) { screen in
                            Text(screen.lyrinotchPickerLabel(modelName: macModelName))
                                .tag(ScreenPickerSelection.specific(displayID: screen.lyrinotchDisplayID))
                        }
                        if case .specific(let id, let name) = model.preferences.screenPlacement,
                           !connectedScreens.contains(where: { $0.lyrinotchDisplayID == id }) {
                            Text(name.isEmpty
                                 ? L10n.t("screen.missing", "\(id)")
                                 : L10n.t("screen.missing_named", name))
                                .tag(ScreenPickerSelection.specific(displayID: id))
                        }
                    }
                    .disabled(connectedScreens.isEmpty)
                }

                if let target = connectedScreens.first(where: { $0.lyrinotchDisplayID == targetDisplayID }) {
                    SettingsHelpText(L10n.t("screen.target", target.lyrinotchPickerLabel(modelName: macModelName)))
                }
                if let messageKey = resolutionReason.messageKey {
                    SettingsHelpText(L10n.t(messageKey))
                }

                SettingsToggle(L10n.t("toggle.hide_fullscreen"), isOn: hideInFullscreenBinding)
            }
            .id("section.screen")

            desktopLyricsSection

            SettingsSection(L10n.t("section.behavior")) {
                SettingsPicker(L10n.t("picker.resting_mode"), selection: preferExpandedBinding) {
                    Text(L10n.t("mode.auto_collapse")).tag(false)
                    Text(L10n.t("mode.keep_expanded")).tag(true)
                }
                .pickerStyle(.segmented)

                SettingsHelpText(L10n.t("help.resting_mode"))

                if !model.preferences.preferExpanded {
                    SettingsPicker(L10n.t("hover.mode.label"), selection: Binding(
                        get: { model.preferences.overlayHoverMode },
                        set: { model.setOverlayHoverMode($0) }
                    )) {
                        ForEach(OverlayHoverMode.allCases, id: \.self) { mode in
                            Text(L10n.t(mode.titleKey)).tag(mode)
                        }
                    }
                    SettingsHelpText(L10n.t("hover.mode.help"))
                    SettingsToggle(
                        L10n.t("toggle.expand_on_track_change"),
                        isOn: expandOnTrackChangeBinding
                    )
                }
            }
            .id("section.behavior")

            SettingsSection(L10n.t("section.interaction")) {
                SettingsToggle(L10n.t("toggle.click_through"), isOn: clickThroughBinding)
                SettingsHelpText(L10n.t("help.click_through"))
            }
            .id("section.interaction")

            SettingsSection(L10n.t("section.expanded_content")) {
                SettingsToggle(L10n.t("toggle.show_track_title"), isOn: showTrackTitleBinding)
                SettingsToggle(L10n.t("toggle.show_adjacent"), isOn: showAdjacentBinding)
                SettingsToggle(L10n.t("toggle.show_timing_controls"), isOn: Binding(
                    get: { model.appearance.showTimingControls },
                    set: { model.setShowTimingControls($0) }
                ))
            }
            .id("section.expanded_content")

            SettingsSection {
                DisclosureGroup(
                    isExpanded: $isAdvancedLayoutExpanded,
                    content: {
                        SettingsSliderRow(
                            L10n.t("layout.vertical_offset", Int(model.preferences.verticalOffset)),
                            value: verticalOffsetBinding,
                            in: -8...32,
                            step: 1
                        )

                        SettingsSliderRow(
                            L10n.t("layout.island_width", Int(model.preferences.islandExtraWidth)),
                            value: islandExtraWidthBinding,
                            in: 0...120,
                            step: 4
                        )

                        Button(L10n.t("button.reset_layout")) {
                            model.resetOverlayLayout()
                        }
                        .disabled(isDefaultLayout)
                    },
                    label: {
                        Label(L10n.t("section.layout"), systemImage: "ruler")
                    }
                )
            }
            .id("section.layout")
        }
        .onChange(of: settingsFocus, initial: true) { _, value in
            if value?.sectionKey == "section.layout" { isAdvancedLayoutExpanded = true }
        }
        .task {
            macModelName = await MacHardwareInfoProvider.shared.modelName()
        }
        .onAppear {
            refreshConnectedScreens()
            updateMouseMonitoring()
        }
        .onDisappear {
            mouseMonitor?.stop()
            mouseMonitor = nil
        }
        .onChange(of: model.preferences.screenPlacement) { _, _ in
            refreshResolution()
            updateMouseMonitoring()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didChangeScreenParametersNotification
            )
        ) { _ in
            refreshConnectedScreens()
        }
    }

    private var desktopLyricsSection: some View {
        SettingsSection(L10n.t("floating_lyrics.section")) {
            SettingsToggle(L10n.t("floating_lyrics.show"), isOn: Binding(
                get: { model.preferences.showsFloatingLyricsWindow },
                set: { model.setFloatingLyricsWindowVisible($0) }
            ))
            if model.preferences.showsFloatingLyricsWindow {
                SettingsToggle(L10n.t("floating_lyrics.lock"), isOn: Binding(
                    get: { model.preferences.floatingLyricsLocked },
                    set: { model.setFloatingLyricsLocked($0) }
                ))
                SettingsHelpText(L10n.t(
                    model.preferences.floatingLyricsLocked ? "floating_lyrics.lock_help" : "floating_lyrics.drag_help"
                ))
                HStack(spacing: 8) {
                    Button(L10n.t("floating_lyrics.reset_position")) {
                        model.resetFloatingLyricsWindowPosition()
                    }
                    .disabled(model.preferences.floatingLyricsWindowPosition == nil)
                    Button(L10n.t("floating_lyrics.reset_size")) {
                        model.resetFloatingLyricsWindowSize()
                    }
                    .disabled(model.preferences.floatingLyricsWindowSize == nil)
                }
            }
            Button {
                model.openAppearanceSettings(for: .desktop)
            } label: {
                Label(L10n.t("floating_lyrics.appearance"), systemImage: "paintbrush")
            }
        }
        .id("floating_lyrics.section")
    }

    private var isDefaultLayout: Bool {
        abs(model.preferences.verticalOffset) < 0.01
            && abs(model.preferences.islandExtraWidth) < 0.01
    }

    private var overlayVisibleBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.isOverlayVisible },
            set: { model.setOverlayVisible($0) }
        )
    }

    private var screenModeBinding: Binding<ScreenModeSelection> {
        Binding(
            get: { ScreenModeSelection(model.preferences.screenPlacement) },
            set: { mode in
                switch mode {
                case .mainDisplay: model.setScreenPlacement(.mainDisplay)
                case .mouseCursor: model.setScreenPlacement(.mouseCursor)
                case .preferNotched: model.setScreenPlacement(.preferNotched)
                case .fixed:
                    guard case .specific = model.preferences.screenPlacement else {
                        let target = ScreenSelector.resolve(
                            for: model.preferences.screenPlacement,
                            screens: connectedScreens,
                            mouseLocation: NSEvent.mouseLocation
                        ).screen
                        if let target {
                            model.setScreenPlacement(.specific(
                                displayID: target.lyrinotchDisplayID,
                                displayName: target.localizedName
                            ))
                        }
                        return
                    }
                }
            }
        )
    }

    private var screenPlacementBinding: Binding<ScreenPickerSelection> {
        Binding(
            get: { ScreenPickerSelection(model.preferences.screenPlacement) },
            set: { selection in
                switch selection {
                case .mouseCursor:
                    model.setScreenPlacement(.mouseCursor)
                case .mainDisplay:
                    model.setScreenPlacement(.mainDisplay)
                case .preferNotched:
                    model.setScreenPlacement(.preferNotched)
                case .specific(let id):
                    if let screen = connectedScreens.first(where: { $0.lyrinotchDisplayID == id }) {
                        model.setScreenPlacement(
                            .specific(displayID: id, displayName: screen.localizedName)
                        )
                    } else if case .specific(let savedID, let savedName) = model.preferences.screenPlacement,
                              savedID == id
                    {
                        // Missing saved screen: keep existing stored name.
                        model.setScreenPlacement(
                            .specific(displayID: id, displayName: savedName)
                        )
                    } else {
                        model.setScreenPlacement(
                            .specific(displayID: id, displayName: "")
                        )
                    }
                }
            }
        )
    }

    private var hideInFullscreenBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.hideInFullscreen },
            set: { model.setHideInFullscreen($0) }
        )
    }

    private var preferExpandedBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.preferExpanded },
            set: { model.setPreferExpanded($0) }
        )
    }

    private var expandOnTrackChangeBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.expandOnTrackChange },
            set: { model.setExpandOnTrackChange($0) }
        )
    }

    private var showTrackTitleBinding: Binding<Bool> {
        Binding(
            get: { model.appearance.showTrackTitle },
            set: { model.setShowTrackTitle($0) }
        )
    }

    private var showAdjacentBinding: Binding<Bool> {
        Binding(
            get: { model.appearance.showAdjacentLines },
            set: { model.setShowAdjacentLines($0) }
        )
    }

    private var clickThroughBinding: Binding<Bool> {
        Binding(
            get: { model.appearance.clickThrough },
            set: { model.setClickThrough($0) }
        )
    }

    private var verticalOffsetBinding: Binding<Double> {
        Binding(
            get: { model.preferences.verticalOffset },
            set: { model.setVerticalOffset($0) }
        )
    }

    private var islandExtraWidthBinding: Binding<Double> {
        Binding(
            get: { model.preferences.islandExtraWidth },
            set: { model.setIslandExtraWidth($0) }
        )
    }

    private func refreshConnectedScreens() {
        connectedScreens = NSScreen.screens
        refreshResolution()
    }

    private func refreshResolution() {
        let result = ScreenSelector.resolve(
            for: model.preferences.screenPlacement,
            screens: connectedScreens,
            mouseLocation: NSEvent.mouseLocation
        )
        let displayID = result.screen?.lyrinotchDisplayID
        // Mouse events can be frequent; only redraw when the resolved display changes.
        if targetDisplayID != displayID { targetDisplayID = displayID }
        if resolutionReason != result.reason { resolutionReason = result.reason }
    }

    private func updateMouseMonitoring() {
        mouseMonitor?.stop()
        mouseMonitor = nil
        guard model.preferences.screenPlacement == .mouseCursor else { return }
        let monitor = MouseEventMonitor(mask: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { _ in
            refreshResolution()
        }
        mouseMonitor = monitor
        monitor.start()
    }
}
