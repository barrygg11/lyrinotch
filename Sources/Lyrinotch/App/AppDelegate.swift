import AppKit

/// Ensures polling / hotkeys start at app launch (not only when the menu opens).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Older builds used the app's shared URLCache for media requests.
    let model = AppModel(legacyResponseCache: .shared)
    private let termination = AppTermination()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        termination.request(prepare: model.prepareForTermination) {
            sender.reply(toApplicationShouldTerminate: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !termination.hasStarted { model.stop() }
    }
}

/// Keep a single outstanding AppKit reply, even if another quit request arrives
/// while a local mutation is suspended. The main actor must remain available to
/// run the very operations we are waiting for.
@MainActor
final class AppTermination {
    private enum Phase { case running, waiting, ready }
    private var phase = Phase.running

    var hasStarted: Bool { phase != .running }

    func request(
        prepare: () -> Task<Void, Never>?,
        reply: @escaping @MainActor () -> Void
    ) -> NSApplication.TerminateReply {
        switch phase {
        case .ready: return .terminateNow
        case .waiting: return .terminateLater
        case .running: phase = .waiting
        }
        guard let pending = prepare() else {
            phase = .ready
            return .terminateNow
        }
        Task {
            await pending.value
            phase = .ready
            reply()
        }
        return .terminateLater
    }
}
