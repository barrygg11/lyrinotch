import Carbon
import LyrinotchCore
import XCTest
@testable import Lyrinotch

final class GlobalHotKeyMonitorTests: XCTestCase {
    @MainActor
    func testPartialFailureRetriesOnlyFailedActionAndStopReleasesEveryRegistration() {
        let backend = HotKeyTestBackend()
        backend.failedActions = [.toggleVisibility]
        let monitor = GlobalHotKeyMonitor(backend: backend)
        monitor.start()
        XCTAssertFalse(monitor.isRegistered)
        XCTAssertEqual(monitor.state(for: .toggleVisibility), .failed)
        XCTAssertEqual(monitor.state(for: .toggleExpand), .registered)
        XCTAssertEqual(backend.installCount, 1)

        backend.failedActions = []
        monitor.start()
        XCTAssertTrue(monitor.isRegistered)
        XCTAssertEqual(backend.installCount, 1)
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 2)
        XCTAssertEqual(backend.registerAttempts[.toggleExpand], 1)
        monitor.stop()
        XCTAssertEqual(backend.unregistered.count, 4)
        XCTAssertEqual(backend.removeCount, 1)
        XCTAssertTrue(GlobalHotKeyAction.allCases.allSatisfy { monitor.state(for: $0) == .disabled })

        monitor.start()
        XCTAssertTrue(monitor.isRegistered)
        XCTAssertEqual(backend.installCount, 2)
        monitor.stop()
    }

    @MainActor
    func testSecondaryShortcutFailureDoesNotReportCompleteRegistration() {
        let backend = HotKeyTestBackend()
        backend.failedActions = [.lyricDelayMinus]
        let monitor = GlobalHotKeyMonitor(backend: backend)
        monitor.start()
        XCTAssertEqual(monitor.state(for: .toggleVisibility), .registered)
        XCTAssertEqual(monitor.state(for: .lyricDelayMinus), .failed)
        XCTAssertFalse(monitor.isRegistered)
        monitor.start()
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 1)
        XCTAssertEqual(backend.registerAttempts[.lyricDelayMinus], 2)
        monitor.stop()
        XCTAssertEqual(backend.unregistered.count, 3)
    }

    @MainActor
    func testHandlerFailureMarksEveryActionFailedWithoutRegisteringShortcuts() {
        let backend = HotKeyTestBackend()
        backend.failHandler = true
        let monitor = GlobalHotKeyMonitor(backend: backend)
        monitor.start()
        XCTAssertFalse(monitor.isRegistered)
        XCTAssertTrue(backend.registerAttempts.isEmpty)
        XCTAssertTrue(GlobalHotKeyAction.allCases.allSatisfy { monitor.state(for: $0) == .failed })
        backend.failHandler = false
        monitor.start()
        XCTAssertTrue(monitor.isRegistered)
        monitor.stop()
    }

    @MainActor
    func testCustomUpdateAndDisableReleaseOldRegistrations() {
        let backend = HotKeyTestBackend()
        let monitor = GlobalHotKeyMonitor(backend: backend)
        monitor.start()
        var bindings = HotKeyBindings.default
        bindings[.toggleVisibility] = HotKeyShortcut(keyCode: 40, modifiers: [.control, .option], displayName: "K")
        bindings[.toggleExpand] = nil
        monitor.start(bindings: bindings)
        XCTAssertEqual(backend.unregistered.count, 2)
        XCTAssertEqual(backend.lastShortcuts[.toggleVisibility]?.keyCode, 40)
        XCTAssertEqual(backend.lastShortcuts[.toggleVisibility]?.modifiers, [.control, .option])
        XCTAssertEqual(monitor.state(for: .toggleExpand), .disabled)
        XCTAssertTrue(monitor.isRegistered)
        XCTAssertEqual(backend.registerAttempts[.lyricDelayPlus], 1)
        monitor.stop()
        XCTAssertEqual(backend.unregistered.count, 5)
    }

    @MainActor
    func testRecordingSuspendsDispatchAndRegistrationsThenRestoresCurrentBindings() {
        let backend = HotKeyTestBackend()
        let monitor = GlobalHotKeyMonitor(backend: backend)
        var calls = 0
        monitor.onToggleVisibility = { calls += 1 }
        monitor.start()
        monitor.handleHotKeyID(1)
        XCTAssertEqual(calls, 1)
        monitor.setRecordingSuspended(true)
        XCTAssertEqual(backend.unregistered.count, 4)
        XCTAssertEqual(monitor.state(for: .toggleVisibility), .suspended)
        monitor.handleHotKeyID(1)
        XCTAssertEqual(calls, 1)
        var bindings = HotKeyBindings.default
        bindings[.toggleExpand] = nil
        monitor.start(bindings: bindings)
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 1)
        monitor.setRecordingSuspended(false)
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 2)
        XCTAssertEqual(monitor.state(for: .toggleExpand), .disabled)
        monitor.handleHotKeyID(1)
        XCTAssertEqual(calls, 2)
        monitor.stop()
        monitor.setRecordingSuspended(false)
        monitor.handleHotKeyID(1)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 2)
    }

    @MainActor
    func testInvalidAndDuplicatePersistedShortcutsAreNeverRegistered() {
        let backend = HotKeyTestBackend()
        let monitor = GlobalHotKeyMonitor(backend: backend)
        var bindings = HotKeyBindings.default
        bindings[.toggleVisibility] = bindings[.toggleExpand]
        bindings[.lyricDelayMinus] = HotKeyShortcut(keyCode: 0, modifiers: [], displayName: "A")
        monitor.start(bindings: bindings)
        XCTAssertEqual(monitor.state(for: .toggleVisibility), .invalid)
        XCTAssertEqual(monitor.state(for: .toggleExpand), .invalid)
        XCTAssertEqual(monitor.state(for: .lyricDelayMinus), .invalid)
        XCTAssertNil(backend.registerAttempts[.toggleVisibility])
        XCTAssertNil(backend.registerAttempts[.lyricDelayMinus])
        XCTAssertEqual(monitor.state(for: .lyricDelayPlus), .registered)
        monitor.stop()
    }

    func testMappingsRemainUnchanged() {
        XCTAssertEqual(GlobalHotKeyAction.allCases.map(\.rawValue), [1, 2, 3, 4])
        XCTAssertEqual(GlobalHotKeyAction.allCases.map(\.shortcut), ["⌘⇧L", "⌘⇧E", "⌘⇧]", "⌘⇧["])
        XCTAssertEqual(GlobalHotKeyAction.allCases.map(\.keyCode), [UInt32(kVK_ANSI_L), UInt32(kVK_ANSI_E), UInt32(kVK_ANSI_RightBracket), UInt32(kVK_ANSI_LeftBracket)])
    }
}

@MainActor
final class HotKeyTestBackend: GlobalHotKeyBackend {
    var failHandler = false
    var failedActions: Set<GlobalHotKeyAction> = []
    var installCount = 0
    var removeCount = 0
    var registerAttempts: [GlobalHotKeyAction: Int] = [:]
    var unregistered: [EventHotKeyRef] = []
    var lastShortcuts: [GlobalHotKeyAction: HotKeyShortcut] = [:]
    func installHandler(_ handler: EventHandlerUPP, userData: UnsafeMutableRawPointer) -> EventHandlerRef? {
        installCount += 1
        return failHandler ? nil : OpaquePointer(bitPattern: 100)
    }
    func register(_ action: GlobalHotKeyAction, shortcut: HotKeyShortcut) -> EventHotKeyRef? {
        lastShortcuts[action] = shortcut
        registerAttempts[action, default: 0] += 1
        return failedActions.contains(action) ? nil : OpaquePointer(bitPattern: Int(action.rawValue))
    }
    func unregister(_ reference: EventHotKeyRef) { unregistered.append(reference) }
    func removeHandler(_ reference: EventHandlerRef) { removeCount += 1 }
}
