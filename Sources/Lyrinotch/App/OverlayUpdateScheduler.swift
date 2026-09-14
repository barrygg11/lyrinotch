import Foundation

/// A replaceable, one-shot timer. There is no sleeping loop while hidden/paused.
@MainActor
final class OverlayUpdateScheduler {
    private var task: Task<Void, Never>?
    private(set) var isScheduled = false

    func schedule(after delay: TimeInterval?, action: @escaping @MainActor () -> Void) {
        cancel()
        guard let delay, delay.isFinite, delay > 0 else { return }
        isScheduled = true
        task = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            self.isScheduled = false
            action()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isScheduled = false
    }

    deinit { task?.cancel() }
}
