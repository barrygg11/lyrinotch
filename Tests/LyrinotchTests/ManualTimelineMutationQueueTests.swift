import XCTest
import LyrinotchCore
@testable import Lyrinotch

final class ManualTimelineMutationQueueTests: XCTestCase {
    @MainActor
    func testAdjacentAutosavesCollapseWithoutCrossingASongOrExplicitMutation() async {
        let queue = ManualTimelineMutationQueue()
        let a = TrackIdentity(track: .empty, source: .spotify)
        let b = TrackIdentity(track: .empty, source: .appleMusic)
        var writes: [Int] = []
        for revision in 1...100 {
            queue.enqueue(coalescingFor: a) { writes.append(revision) }
        }
        queue.enqueue(coalescingFor: b) { writes.append(101) }
        queue.enqueue(coalescingFor: a) { writes.append(102) }
        queue.enqueue { writes.append(103) }
        queue.enqueue(coalescingFor: a) { writes.append(104) }
        queue.enqueue(coalescingFor: a) { writes.append(105) }
        let barrier = queue.beginTermination()
        queue.enqueue(coalescingFor: a) { writes.append(106) }
        await barrier?.value
        XCTAssertEqual(writes, [100, 101, 102, 103, 105])
    }

    @MainActor
    func testStartedWriteCompletesBeforeLatestPendingUndo() async {
        let queue = ManualTimelineMutationQueue()
        let id = TrackIdentity(track: .empty)
        let gate = ManualMutationQueueGate()
        var writes: [String] = []
        queue.enqueue(coalescingFor: id) {
            await gate.suspend()
            writes.append("first")
        }
        await gate.waitUntilSuspended()
        queue.enqueue(coalescingFor: id) { writes.append("obsolete") }
        queue.enqueue(coalescingFor: id) { writes.append("undo") }
        await gate.resume()
        await queue.waitForIdle()
        XCTAssertEqual(writes, ["first", "undo"])
    }

    @MainActor
    func testEnqueuedMutationsRunInUserActionOrder() async {
        let queue = ManualTimelineMutationQueue()
        let gate = ManualMutationQueueGate()
        let recorder = ManualMutationRecorder()

        let first = queue.enqueue {
            await gate.suspend()
            await recorder.append(1)
        }
        let second = queue.enqueue {
            await recorder.append(2)
        }

        await gate.waitUntilSuspended()
        for _ in 0..<20 { await Task.yield() }
        let whileBlocked = await recorder.values()
        XCTAssertEqual(whileBlocked, [])

        await gate.resume()
        await first.value
        await second.value

        let completed = await recorder.values()
        XCTAssertEqual(completed, [1, 2])
    }
}

private actor ManualMutationQueueGate {
    private var isSuspended = false
    private var continuation: CheckedContinuation<Void, Never>?

    func suspend() async {
        isSuspended = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilSuspended() async {
        while !isSuspended {
            await Task.yield()
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private actor ManualMutationRecorder {
    private var recorded: [Int] = []

    func append(_ value: Int) {
        recorded.append(value)
    }

    func values() -> [Int] {
        recorded
    }
}
