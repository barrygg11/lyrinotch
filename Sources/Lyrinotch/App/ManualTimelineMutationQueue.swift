import Foundation
import LyrinotchCore

/// Preserves user-action order for durable manual-lyrics mutations that cross
/// actor boundaries. Operations are intentionally not cancelled on track
/// navigation: an explicit save/removal still belongs to its captured track.
@MainActor
final class ManualTimelineMutationQueue {
    private final class Write {
        let identity: TrackIdentity?
        var operation: @MainActor @Sendable () async -> Void

        init(identity: TrackIdentity?, operation: @escaping @MainActor @Sendable () async -> Void) {
            self.identity = identity
            self.operation = operation
        }
    }

    private var tail: Task<Void, Never>?
    private var pending: Write?
    private(set) var isTerminating = false

    @discardableResult
    func enqueue(
        coalescingFor identity: TrackIdentity? = nil,
        _ operation: @escaping @MainActor @Sendable () async -> Void
    ) -> Task<Void, Never> {
        guard !isTerminating else { return Task {} }
        // Only replace an adjacent autosave that has not started yet.
        // Explicit edits, clears and writes for other songs are barriers.
        if let identity, let pending, pending.identity == identity, let tail {
            pending.operation = operation
            return tail
        }
        let write = Write(identity: identity, operation: operation)
        pending = write
        let predecessor = tail
        let task = Task { [weak self] in
            await predecessor?.value
            if self?.pending === write { self?.pending = nil }
            await write.operation()
            if self?.pending == nil { self?.tail = nil }
        }
        tail = task
        return task
    }

    /// Seal the queue and capture the last accepted mutation in one main-actor
    /// turn. Every earlier operation runs before this task can complete.
    func beginTermination() -> Task<Void, Never>? {
        isTerminating = true
        return tail
    }

    func waitForIdle() async {
        while let pending = tail { await pending.value }
    }
}
