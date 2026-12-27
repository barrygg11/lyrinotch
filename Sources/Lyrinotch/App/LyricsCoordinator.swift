import Foundation
import LyrinotchCore

/// Resolves the timeline shared by playback and the editors. Local edits are
/// serialized independently of cancellable provider requests.
@MainActor
final class LyricsCoordinator {
    let service: LyricsService
    let tapSyncStore: TapSyncProjectStore
    let mutations = ManualTimelineMutationQueue()
    private let lyricsSnapshotOverride: ((Track) async -> LyricsSnapshot)?
    private var fetchTask: Task<Void, Never>?

    init(
        service: LyricsService,
        tapSyncStore: TapSyncProjectStore,
        lyricsSnapshotOverride: ((Track) async -> LyricsSnapshot)? = nil
    ) {
        self.service = service
        self.tapSyncStore = tapSyncStore
        self.lyricsSnapshotOverride = lyricsSnapshotOverride
    }

    func cancelFetch() {
        fetchTask?.cancel()
        fetchTask = nil
    }

    func fetch(
        _ track: Track,
        publish: @escaping @MainActor (LyricsSnapshot) async -> Void
    ) -> Task<Void, Never> {
        cancelFetch()
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let snapshot = await self.loadSnapshot(for: track)
            guard !Task.isCancelled else { return }
            await publish(snapshot)
            if !Task.isCancelled { self.fetchTask = nil }
        }
        fetchTask = task
        return task
    }

    func loadSnapshot(for track: Track) async -> LyricsSnapshot {
        let startedAt = Date()
        let fetched: LyricsSnapshot
        if let lyricsSnapshotOverride {
            fetched = await lyricsSnapshotOverride(track)
        } else {
            fetched = await service.snapshot(for: track)
        }
        let snapshot: LyricsSnapshot
        if let project = tapSyncStore.project(
            for: track,
            source: track.source,
            matching: fetched
        ), !project.anchors.isEmpty,
           let resolved = try? project.syncedSnapshot()
        {
            snapshot = resolved
        } else {
            snapshot = fetched
        }
        AppDiagnostics.shared.recordLyrics(
            availability: snapshot.availability,
            source: snapshot.source,
            lineCount: snapshot.lines.count,
            latencyMilliseconds: Int(Date().timeIntervalSince(startedAt) * 1_000)
        )
        return snapshot
    }

    func persist(
        _ snapshot: LyricsSnapshot?,
        for track: Track,
        source: MusicPlayerSource?,
        autosave: Bool = false
    ) {
        let identity = autosave ? TrackIdentity(track: track, source: source) : nil
        mutations.enqueue(coalescingFor: identity) { [service] in
            if let snapshot {
                _ = await service.apply(
                    manualSnapshot: snapshot,
                    to: track,
                    source: source
                )
            } else {
                await service.removePinnedLyrics(for: track, source: source)
            }
        }
    }

    /// Compute the edited timeline once for both presentation and persistence.
    /// Undoing the final anchor restores a manual base or removes an automatic pin.
    @discardableResult
    func autosave(
        _ project: TapSyncProject,
        for track: Track,
        source: MusicPlayerSource?
    ) -> LyricsSnapshot? {
        let timeline = project.anchors.isEmpty ? nil : try? project.syncedSnapshot()
        let manualBase = project.baseLyrics.selectionReason == .manuallySelected ? project.baseLyrics : nil
        persist(timeline ?? manualBase, for: track, source: source, autosave: true)
        return timeline
    }
}
