import Foundation

public enum GlobalHotKeyAction: UInt32, Codable, CaseIterable, Identifiable, Sendable {
    case toggleVisibility = 1
    case toggleExpand = 2
    case lyricDelayPlus = 3
    case lyricDelayMinus = 4
    case toggleDesktopLyrics = 5
    case toggleDesktopLock = 6

    public var id: UInt32 { rawValue }
    public var titleKey: String {
        switch self {
        case .toggleVisibility: "hotkey.action.visibility"
        case .toggleExpand: "hotkey.action.expand"
        case .lyricDelayPlus: "hotkey.action.delay_plus"
        case .lyricDelayMinus: "hotkey.action.delay_minus"
        case .toggleDesktopLyrics: "hotkey.action.desktop"
        case .toggleDesktopLock: "hotkey.action.desktop_lock"
        }
    }
    public var defaultShortcut: HotKeyShortcut {
        switch self {
        case .toggleVisibility: HotKeyShortcut(keyCode: 37, modifiers: [.command, .shift], displayName: "L")
        case .toggleExpand: HotKeyShortcut(keyCode: 14, modifiers: [.command, .shift], displayName: "E")
        case .lyricDelayPlus: HotKeyShortcut(keyCode: 30, modifiers: [.command, .shift], displayName: "]")
        case .lyricDelayMinus: HotKeyShortcut(keyCode: 33, modifiers: [.command, .shift], displayName: "[")
        case .toggleDesktopLyrics: HotKeyShortcut(keyCode: 37, modifiers: [.option, .command, .shift], displayName: "L")
        case .toggleDesktopLock: HotKeyShortcut(keyCode: 40, modifiers: [.option, .command, .shift], displayName: "K")
        }
    }
    public var shortcut: String { defaultShortcut.displayString }
    public var keyCode: UInt32 { defaultShortcut.keyCode }
}

public struct HotKeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let command = Self(rawValue: 1 << 0)
    public static let control = Self(rawValue: 1 << 1)
    public static let option = Self(rawValue: 1 << 2)
    public static let shift = Self(rawValue: 1 << 3)
    public static let supported: Self = [.command, .control, .option, .shift]

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(UInt32.self)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct HotKeyShortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: HotKeyModifiers
    /// The key's keyboard-layout display name, without modifier symbols.
    public var displayName: String

    public init(keyCode: UInt32, modifiers: HotKeyModifiers, displayName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayName = displayName
    }

    public var displayString: String {
        let symbols: [(HotKeyModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.command, "⌘"), (.shift, "⇧")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + displayName
    }
}

/// Missing keys migrate to the old defaults; explicit null means disabled.
public struct HotKeyBindings: Codable, Equatable, Sendable {
    public var toggleVisibility: HotKeyShortcut?
    public var toggleExpand: HotKeyShortcut?
    public var lyricDelayPlus: HotKeyShortcut?
    public var lyricDelayMinus: HotKeyShortcut?
    /// Desktop actions are opt-in. Never claim additional global shortcuts
    /// when reading a user's original four bindings.
    public var toggleDesktopLyrics: HotKeyShortcut?
    public var toggleDesktopLock: HotKeyShortcut?

    public init(
        toggleVisibility: HotKeyShortcut? = GlobalHotKeyAction.toggleVisibility.defaultShortcut,
        toggleExpand: HotKeyShortcut? = GlobalHotKeyAction.toggleExpand.defaultShortcut,
        lyricDelayPlus: HotKeyShortcut? = GlobalHotKeyAction.lyricDelayPlus.defaultShortcut,
        lyricDelayMinus: HotKeyShortcut? = GlobalHotKeyAction.lyricDelayMinus.defaultShortcut,
        toggleDesktopLyrics: HotKeyShortcut? = nil,
        toggleDesktopLock: HotKeyShortcut? = nil
    ) {
        self.toggleVisibility = toggleVisibility
        self.toggleExpand = toggleExpand
        self.lyricDelayPlus = lyricDelayPlus
        self.lyricDelayMinus = lyricDelayMinus
        self.toggleDesktopLyrics = toggleDesktopLyrics
        self.toggleDesktopLock = toggleDesktopLock
    }
    public static let `default` = Self()

    public subscript(action: GlobalHotKeyAction) -> HotKeyShortcut? {
        get {
            switch action {
            case .toggleVisibility: toggleVisibility
            case .toggleExpand: toggleExpand
            case .lyricDelayPlus: lyricDelayPlus
            case .lyricDelayMinus: lyricDelayMinus
            case .toggleDesktopLyrics: toggleDesktopLyrics
            case .toggleDesktopLock: toggleDesktopLock
            }
        }
        set {
            switch action {
            case .toggleVisibility: toggleVisibility = newValue
            case .toggleExpand: toggleExpand = newValue
            case .lyricDelayPlus: lyricDelayPlus = newValue
            case .lyricDelayMinus: lyricDelayMinus = newValue
            case .toggleDesktopLyrics: toggleDesktopLyrics = newValue
            case .toggleDesktopLock: toggleDesktopLock = newValue
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case toggleVisibility, toggleExpand, lyricDelayPlus, lyricDelayMinus
        case toggleDesktopLyrics, toggleDesktopLock
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        for (key, action): (CodingKeys, GlobalHotKeyAction) in [
            (.toggleVisibility, .toggleVisibility), (.toggleExpand, .toggleExpand),
            (.lyricDelayPlus, .lyricDelayPlus), (.lyricDelayMinus, .lyricDelayMinus),
            (.toggleDesktopLyrics, .toggleDesktopLyrics), (.toggleDesktopLock, .toggleDesktopLock)
        ] where c.contains(key) {
            self[action] = try c.decodeIfPresent(HotKeyShortcut.self, forKey: key)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(toggleVisibility, forKey: .toggleVisibility)
        try c.encode(toggleExpand, forKey: .toggleExpand)
        try c.encode(lyricDelayPlus, forKey: .lyricDelayPlus)
        try c.encode(lyricDelayMinus, forKey: .lyricDelayMinus)
        // Missing desktop keys already decode as disabled. Keep the original
        // four-key format until a desktop shortcut has actually been enabled.
        try c.encodeIfPresent(toggleDesktopLyrics, forKey: .toggleDesktopLyrics)
        try c.encodeIfPresent(toggleDesktopLock, forKey: .toggleDesktopLock)
    }
}

public enum HotKeyValidationError: Error, Equatable, Sendable {
    case modifierRequired
    case reservedCombination
    case unsupportedKey
    case duplicate(GlobalHotKeyAction)

    public var messageKey: String {
        switch self {
        case .modifierRequired: "hotkey.error.modifier"
        case .reservedCombination: "hotkey.error.reserved"
        case .unsupportedKey: "hotkey.error.unsupported"
        case .duplicate: "hotkey.error.duplicate"
        }
    }
}

extension HotKeyBindings {
    public func validationError(for shortcut: HotKeyShortcut, action: GlobalHotKeyAction) -> HotKeyValidationError? {
        let modifiers = shortcut.modifiers
        guard !modifiers.intersection([.command, .control, .option]).isEmpty else {
            return .modifierRequired
        }
        // Modifier keys, Escape and unsupported virtual keys cannot be actions.
        let nonActionKeys: Set<UInt32> = [53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard shortcut.keyCode <= 126,
              !nonActionKeys.contains(shortcut.keyCode),
              modifiers.subtracting(.supported).isEmpty,
              !shortcut.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return .unsupportedKey }

        // Preserve standard editing/application commands and system navigation.
        // These cannot be reliably reserved through Carbon on every macOS version.
        let standardCommandKeys: Set<UInt32> = [0, 1, 6, 7, 8, 9, 12, 13, 15, 17, 31, 35, 3, 4, 45, 46, 48, 49, 51]
        if modifiers.contains(.command), modifiers.intersection([.control, .option]).isEmpty,
           standardCommandKeys.contains(shortcut.keyCode) {
            return .reservedCombination
        }
        if shortcut.keyCode == 49, modifiers.contains(.control) || modifiers.contains(.command) {
            return .reservedCombination
        }
        if shortcut.keyCode == 12, modifiers.contains([.control, .command]) {
            return .reservedCombination
        }
        if shortcut.keyCode == 48 || [123, 124, 125, 126].contains(shortcut.keyCode), modifiers.contains(.control) {
            return .reservedCombination
        }
        if let duplicate = GlobalHotKeyAction.allCases.first(where: { other in
            other != action && self[other]?.keyCode == shortcut.keyCode && self[other]?.modifiers == shortcut.modifiers
        }) {
            return .duplicate(duplicate)
        }
        return nil
    }
}
