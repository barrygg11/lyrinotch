import AppKit
import Observation
import LyrinotchCore

/// Owns one recorder for the settings pane. Every exit path removes the local
/// monitor before restoring the currently configured global shortcuts.
@MainActor
@Observable
final class HotKeyRecordingSession {
    private(set) var action: GlobalHotKeyAction?
    private(set) var error: HotKeyValidationError?
    @ObservationIgnored private let monitor: GlobalHotKeyMonitor
    @ObservationIgnored private var eventMonitor: Any?
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []
    @ObservationIgnored private var accept: ((HotKeyShortcut) -> HotKeyValidationError?)?
    @ObservationIgnored private var didEnd: (() -> Void)?

    init(monitor: GlobalHotKeyMonitor? = nil) {
        self.monitor = monitor ?? .shared
    }

    func begin(
        action: GlobalHotKeyAction,
        onAccept: @escaping (HotKeyShortcut) -> HotKeyValidationError?,
        onEnd: @escaping () -> Void
    ) {
        cancel()
        self.action = action
        error = nil
        accept = onAccept
        didEnd = onEnd
        monitor.setRecordingSuspended(true)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self, self.action != nil else { return false }
                if !event.isARepeat {
                    self.receive(
                        keyCode: UInt32(event.keyCode),
                        modifiers: Self.modifiers(from: event.modifierFlags),
                        displayName: Self.displayName(for: event)
                    )
                }
                return true
            }
            return consumed ? nil : event
        }
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            notifications.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        }
    }

    func receive(keyCode: UInt32, modifiers: HotKeyModifiers, displayName: String) {
        guard action != nil else { return }
        if keyCode == 53 { cancel(); return }
        let shortcut = HotKeyShortcut(keyCode: keyCode, modifiers: modifiers, displayName: displayName)
        if let failure = accept?(shortcut) {
            error = failure
            return
        }
        cancel()
    }

    func cancel() {
        guard action != nil else { return }
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications.removeAll()
        action = nil
        error = nil
        accept = nil
        let completion = didEnd
        didEnd = nil
        monitor.setRecordingSuspended(false)
        completion?()
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> HotKeyModifiers {
        var result: HotKeyModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }

    private static func displayName(for event: NSEvent) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 71: "⌧", 76: "⌤", 114: "Help",
            115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
            106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"
        ]
        if let name = special[event.keyCode] { return name }
        return (event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? "").uppercased()
    }
}
