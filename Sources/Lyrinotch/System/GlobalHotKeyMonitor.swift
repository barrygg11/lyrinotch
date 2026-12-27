import AppKit
import Carbon
import Observation
import LyrinotchCore

enum HotKeyRegistrationState {
    case disabled, registered, failed, invalid, suspended
}

/// The Carbon boundary keeps registration failures testable without reserving
/// real system shortcuts in tests.
@MainActor
protocol GlobalHotKeyBackend {
    func installHandler(_ handler: EventHandlerUPP, userData: UnsafeMutableRawPointer) -> EventHandlerRef?
    func register(_ action: GlobalHotKeyAction, shortcut: HotKeyShortcut) -> EventHotKeyRef?
    func unregister(_ reference: EventHotKeyRef)
    func removeHandler(_ reference: EventHandlerRef)
}

@MainActor
private struct CarbonHotKeyBackend: GlobalHotKeyBackend {
    func installHandler(_ handler: EventHandlerUPP, userData: UnsafeMutableRawPointer) -> EventHandlerRef? {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var reference: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, userData, &reference)
        return status == noErr ? reference : nil
    }

    func register(_ action: GlobalHotKeyAction, shortcut: HotKeyShortcut) -> EventHotKeyRef? {
        var modifiers: UInt32 = 0
        if shortcut.modifiers.contains(.command) { modifiers |= UInt32(cmdKey) }
        if shortcut.modifiers.contains(.control) { modifiers |= UInt32(controlKey) }
        if shortcut.modifiers.contains(.option) { modifiers |= UInt32(optionKey) }
        if shortcut.modifiers.contains(.shift) { modifiers |= UInt32(shiftKey) }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, modifiers,
            EventHotKeyID(signature: OSType(0x4C595249), id: action.rawValue),
            GetApplicationEventTarget(), 0, &reference
        )
        return status == noErr ? reference : nil
    }

    func unregister(_ reference: EventHotKeyRef) { UnregisterEventHotKey(reference) }
    func removeHandler(_ reference: EventHandlerRef) { RemoveEventHandler(reference) }
}

/// Registers each enabled shortcut independently and reports its actual status.
@MainActor
@Observable
final class GlobalHotKeyMonitor {
    static let shared = GlobalHotKeyMonitor()

    @ObservationIgnored private let backend: any GlobalHotKeyBackend
    @ObservationIgnored private var references: [GlobalHotKeyAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var registeredShortcuts: [GlobalHotKeyAction: HotKeyShortcut] = [:]
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    private var states: [GlobalHotKeyAction: HotKeyRegistrationState] = [:]
    private var bindings = HotKeyBindings.default
    private var isRunning = false
    private(set) var isRecordingSuspended = false

    var onToggleVisibility: (() -> Void)?
    var onToggleExpand: (() -> Void)?
    var onLyricDelayPlus: (() -> Void)?
    var onLyricDelayMinus: (() -> Void)?
    var onToggleDesktopLyrics: (() -> Void)?
    var onToggleDesktopLock: (() -> Void)?

    init(backend: (any GlobalHotKeyBackend)? = nil) {
        self.backend = backend ?? CarbonHotKeyBackend()
    }

    var isRegistered: Bool {
        let enabled = GlobalHotKeyAction.allCases.filter { bindings[$0] != nil }
        return !enabled.isEmpty && enabled.allSatisfy { state(for: $0) == .registered }
    }

    func state(for action: GlobalHotKeyAction) -> HotKeyRegistrationState {
        states[action] ?? .disabled
    }

    func start(bindings: HotKeyBindings? = nil) {
        if let bindings { self.bindings = bindings }
        isRunning = true
        synchronize()
    }

    func setRecordingSuspended(_ suspended: Bool) {
        guard isRecordingSuspended != suspended else { return }
        isRecordingSuspended = suspended
        synchronize()
    }

    private func synchronize() {
        // Release changed, disabled or suspended keys before reserving replacements.
        for action in GlobalHotKeyAction.allCases {
            let shortcut = bindings[action]
            let canRegister = isRunning && !isRecordingSuspended && shortcut.map {
                bindings.validationError(for: $0, action: action) == nil
            } == true
            if !canRegister || registeredShortcuts[action] != shortcut,
               let reference = references.removeValue(forKey: action) {
                backend.unregister(reference)
                registeredShortcuts[action] = nil
            }
            if !isRunning || shortcut == nil {
                states[action] = .disabled
            } else if isRecordingSuspended {
                states[action] = .suspended
            } else if !canRegister {
                states[action] = .invalid
            } else if references[action] == nil {
                states[action] = .failed
            }
        }

        let pending = GlobalHotKeyAction.allCases.filter { states[$0] == .failed }
        if pending.isEmpty && references.isEmpty {
            removeHandler()
            return
        }
        if handlerRef == nil, !pending.isEmpty {
            let handler: EventHandlerUPP = { _, event, userData in
                guard let event, let userData else { return noErr }
                var id = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id
                )
                guard status == noErr, id.signature == OSType(0x4C595249) else { return noErr }
                // Application event handlers run on the main event loop. Dispatch
                // synchronously so recording/stop cannot leave queued raw pointers.
                MainActor.assumeIsolated {
                    Unmanaged<GlobalHotKeyMonitor>.fromOpaque(userData).takeUnretainedValue().handleHotKeyID(id.id)
                }
                return noErr
            }
            handlerRef = backend.installHandler(handler, userData: Unmanaged.passUnretained(self).toOpaque())
        }
        guard handlerRef != nil else { return }
        for action in pending {
            guard let shortcut = bindings[action] else { continue }
            if let reference = backend.register(action, shortcut: shortcut) {
                references[action] = reference
                registeredShortcuts[action] = shortcut
                states[action] = .registered
            }
        }
    }

    func handleHotKeyID(_ rawValue: UInt32) {
        guard isRunning, !isRecordingSuspended,
              let action = GlobalHotKeyAction(rawValue: rawValue),
              state(for: action) == .registered else { return }
        switch action {
        case .toggleVisibility: onToggleVisibility?()
        case .toggleExpand: onToggleExpand?()
        case .lyricDelayPlus: onLyricDelayPlus?()
        case .lyricDelayMinus: onLyricDelayMinus?()
        case .toggleDesktopLyrics: onToggleDesktopLyrics?()
        case .toggleDesktopLock: onToggleDesktopLock?()
        }
    }

    func stop() {
        isRunning = false
        synchronize()
    }

    private func removeHandler() {
        if let handlerRef { backend.removeHandler(handlerRef) }
        handlerRef = nil
    }
}
