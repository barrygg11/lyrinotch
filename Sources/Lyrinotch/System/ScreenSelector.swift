import AppKit
import LyrinotchCore

/// Picks which `NSScreen` should host the overlay.
enum ScreenSelector {
    enum ResolutionReason: Equatable {
        case none
        case noDisplays
        case cursorOutsideDisplays
        case savedDisplayNameMatch
        case savedDisplayUnavailable
        case legacyBuiltIn
        case legacyPrimary

        var messageKey: String? {
            switch self {
            case .none: nil
            case .noDisplays: "screen.no_displays"
            case .cursorOutsideDisplays: "screen.fallback_cursor"
            case .savedDisplayNameMatch: "screen.fallback_name"
            case .savedDisplayUnavailable: "screen.fallback_missing"
            case .legacyBuiltIn: "screen.fallback_notched"
            case .legacyPrimary: "screen.fallback_legacy_main"
            }
        }
    }

    struct Resolution {
        let screen: NSScreen?
        let reason: ResolutionReason
    }

    static func screen(for placement: ScreenPlacement) -> NSScreen? {
        resolve(for: placement).screen
    }

    static func resolve(for placement: ScreenPlacement) -> Resolution {
        resolve(for: placement, screens: NSScreen.screens, mouseLocation: NSEvent.mouseLocation)
    }

    static func resolve(
        for placement: ScreenPlacement,
        screens: [NSScreen],
        mouseLocation: NSPoint
    ) -> Resolution {
        guard let primaryScreen = screens.first else {
            return Resolution(screen: nil, reason: .noDisplays)
        }
        // AppKit puts the system primary (menu-bar) display first. NSScreen.main
        // instead follows keyboard focus and can point to a secondary display.
        switch placement {
        case .mouseCursor:
            if let hit = screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
                return Resolution(screen: hit, reason: .none)
            }
            return Resolution(screen: primaryScreen, reason: .cursorOutsideDisplays)

        case .specific(let displayID, let displayName):
            if let match = screens.first(where: { $0.lyrinotchDisplayID == displayID }) {
                return Resolution(screen: match, reason: .none)
            }
            // ID can change after sleep / cable swap — fall back to last known name.
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               let byName = screens.first(where: { $0.localizedName == trimmed })
            {
                return Resolution(screen: byName, reason: .savedDisplayNameMatch)
            }
            return Resolution(screen: primaryScreen, reason: .savedDisplayUnavailable)

        case .mainDisplay:
            return Resolution(screen: primaryScreen, reason: .none)

        case .preferNotched:
            if let notched = screens.first(where: NotchGeometry.isNotchedDisplay) {
                return Resolution(screen: notched, reason: .none)
            }
            if let builtIn = screens.first(where: { $0.isBuiltinDisplay })
                ?? screens.first(where: isBuiltInName)
            {
                return Resolution(screen: builtIn, reason: .legacyBuiltIn)
            }
            return Resolution(screen: primaryScreen, reason: .legacyPrimary)
        }
    }

    private static func isBuiltInName(_ screen: NSScreen) -> Bool {
        let name = screen.localizedName.lowercased()
        return name.contains("built-in")
            || name.contains("color lcd")
            || name.contains("內建")
            || name.contains("内建")
    }
}

extension NSScreen {
    // The expanded view can render 20 times a second. Resolve the display UUID
    // once per live NSScreen, letting the entry expire when AppKit replaces it.
    @MainActor private static let themeIDs = NSMapTable<NSScreen, NSString>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )

    /// Unlike the numeric display ID, the UUID normally survives a cable swap or restart.
    @MainActor var lyrinotchThemeID: String {
        if let cached = NSScreen.themeIDs.object(forKey: self) { return cached as String }
        let id = lyrinotchDisplayID
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
            return "display-\(id)"
        }
        let result = CFUUIDCreateString(nil, uuid) as String
        NSScreen.themeIDs.setObject(result as NSString, forKey: self)
        return result
    }

    @MainActor func lyricsTheme(in overrides: [String: LyricsTheme], fallback: LyricsTheme) -> LyricsTheme {
        overrides.isEmpty ? fallback : (overrides[lyrinotchThemeID] ?? fallback)
    }

    /// `CGDirectDisplayID` for persistence / picker tags.
    var lyrinotchDisplayID: UInt32 {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return 0
        }
        return number.uint32Value
    }

    /// Picker label: system localized name, with a short role hint when useful.
    func lyrinotchPickerLabel(modelName: String?) -> String {
        let base = DisplayNameFormatter.baseName(
            rawName: localizedName,
            displayID: lyrinotchDisplayID,
            isBuiltIn: isBuiltinDisplay,
            localizedBuiltInName: L10n.t("screen.builtin"),
            modelName: modelName
        )
        return DisplayNameFormatter.pickerLabel(
            baseName: base,
            isMain: self == NSScreen.screens.first,
            localizedMainRole: L10n.t("screen.hint_main")
        )
    }

    /// Heuristic: menu bar + dock both gone usually means a fullscreen space.
    var lyrinotchLooksFullscreenOccupied: Bool {
        let menuBarH = frame.maxY - visibleFrame.maxY
        let dockH = visibleFrame.minY - frame.minY
        return menuBarH < 2 && dockH < 2
    }
}
