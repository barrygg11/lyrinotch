import AppKit
import XCTest
import LyrinotchCore
@testable import Lyrinotch

final class HotKeyRecordingSessionTests: XCTestCase {
    @MainActor
    func testEscapeCancelsRecordingAndResumesWithoutSaving() {
        let monitor = GlobalHotKeyMonitor(backend: HotKeyTestBackend())
        monitor.start()
        let recorder = HotKeyRecordingSession(monitor: monitor)
        var accepted = false
        var ended = 0
        recorder.begin(action: .toggleVisibility, onAccept: { _ in accepted = true; return nil }, onEnd: { ended += 1 })
        XCTAssertTrue(monitor.isRecordingSuspended)
        recorder.receive(keyCode: 53, modifiers: [], displayName: "Escape")
        XCTAssertFalse(accepted)
        XCTAssertNil(recorder.action)
        XCTAssertFalse(monitor.isRecordingSuspended)
        XCTAssertTrue(monitor.isRegistered)
        XCTAssertEqual(ended, 1)
        recorder.cancel()
        XCTAssertEqual(ended, 1)
        monitor.stop()
    }

    @MainActor
    func testInvalidCombinationStaysInRecordingAndValidCombinationFinishes() {
        let monitor = GlobalHotKeyMonitor(backend: HotKeyTestBackend())
        monitor.start()
        let recorder = HotKeyRecordingSession(monitor: monitor)
        var saved: HotKeyShortcut?
        recorder.begin(action: .toggleVisibility, onAccept: { shortcut in
            if let error = HotKeyBindings.default.validationError(for: shortcut, action: .toggleVisibility) { return error }
            saved = shortcut
            return nil
        }, onEnd: {})
        recorder.receive(keyCode: 14, modifiers: [.command, .shift], displayName: "E")
        XCTAssertEqual(recorder.error, .duplicate(.toggleExpand))
        XCTAssertEqual(recorder.action, .toggleVisibility)
        XCTAssertTrue(monitor.isRecordingSuspended)
        recorder.receive(keyCode: 40, modifiers: [.control, .option], displayName: "K")
        XCTAssertEqual(saved?.keyCode, 40)
        XCTAssertNil(recorder.action)
        XCTAssertNil(recorder.error)
        XCTAssertFalse(monitor.isRecordingSuspended)
        monitor.stop()
    }

    @MainActor
    func testLeavingAppCancelsRecordingAndRestoresShortcuts() {
        let monitor = GlobalHotKeyMonitor(backend: HotKeyTestBackend())
        monitor.start()
        let recorder = HotKeyRecordingSession(monitor: monitor)
        recorder.begin(action: .toggleVisibility, onAccept: { _ in nil }, onEnd: {})
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertNil(recorder.action)
        XCTAssertFalse(monitor.isRecordingSuspended)
        XCTAssertTrue(monitor.isRegistered)
        monitor.stop()
    }

    @MainActor
    func testCancelAfterAppStopsDoesNotReactivateShortcuts() {
        let backend = HotKeyTestBackend()
        let monitor = GlobalHotKeyMonitor(backend: backend)
        monitor.start()
        let recorder = HotKeyRecordingSession(monitor: monitor)
        recorder.begin(action: .toggleVisibility, onAccept: { _ in nil }, onEnd: {})
        monitor.stop()
        recorder.cancel()
        XCTAssertFalse(monitor.isRegistered)
        XCTAssertEqual(backend.registerAttempts[.toggleVisibility], 1)
    }
}
