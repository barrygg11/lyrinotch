import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class LyricsSearchStateTests: XCTestCase {
    @MainActor
    func testSelectingPreviewDoesNotReplaceCurrentLyrics() {
        let model = AppModel(store: .ephemeral(), rendersOverlay: false)
        let current = LyricsSnapshot(availability: .plain, plainLines: ["Current lyrics"])
        model.lyrics = current
        model.lyricsSearch.prepare(for: makeTrack(id: "current", name: "Current"), trackKey: "current")
        model.lyricsSearch.hits = [makeHit(id: "candidate")]
        model.lyricsSearch.selectedHitID = "candidate"
        XCTAssertNotNil(model.lyricsSearch.selectedHit)
        XCTAssertEqual(model.lyrics, current)
        model.stop()
    }

    @MainActor
    func testPreviewSelectionIsClearedByNewSearchTrackChangeAndClose() async {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "old", name: "Old"), trackKey: "old")
        let hit = makeHit(id: "preview")
        state.hits = [hit]
        state.selectedHitID = hit.id
        XCTAssertEqual(state.selectedHit?.snapshot, hit.snapshot)
        state.setFollowsPlayback(true)
        XCTAssertTrue(state.followsPlayback)
        state.run(search: { _ in [hit] })
        XCTAssertNil(state.selectedHit)
        XCTAssertNil(state.previewTimeline)
        XCTAssertFalse(state.followsPlayback)
        await waitUntil { !state.isSearching }
        XCTAssertNil(state.selectedHitID)
        state.selectedHitID = hit.id
        XCTAssertNotNil(state.selectedHit)
        state.setFollowsPlayback(true)
        XCTAssertTrue(state.followsPlayback)
        state.trackDidChange(to: makeTrack(id: "new", name: "New"), trackKey: "new")
        XCTAssertNil(state.selectedHit)
        XCTAssertNil(state.selectedHitID)
        XCTAssertNil(state.previewTimeline)
        XCTAssertFalse(state.followsPlayback)
        state.hits = [hit]
        state.selectedHitID = hit.id
        state.setFollowsPlayback(true)
        state.stop()
        XCTAssertNil(state.selectedHit)
        XCTAssertNil(state.previewTimeline)
        XCTAssertFalse(state.followsPlayback)
    }

    @MainActor
    func testFollowIsOptInForTimedHitsAndStopsWhenSelectionIsHiddenOrUntimed() {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song")
        var plain = makeHit(id: "plain")
        plain.hasSynced = false
        plain.snapshot = LyricsSnapshot(availability: .plain, plainLines: ["Untimed"])
        state.hits = [makeHit(id: "a"), makeHit(id: "b"), plain]
        state.selectedHitID = "a"
        XCTAssertFalse(state.followsPlayback)
        state.setFollowsPlayback(true)
        state.selectedHitID = "b"
        XCTAssertTrue(state.followsPlayback)
        state.setFollowsPlayback(false)
        XCTAssertFalse(state.followsPlayback)
        XCTAssertEqual(state.selectedHitID, "b")

        state.setFollowsPlayback(true)
        state.sourceFilter = "hidden"
        XCTAssertFalse(state.followsPlayback)
        XCTAssertNil(state.previewTimeline)
        state.clearFilters()
        state.selectedHitID = "a"
        state.setFollowsPlayback(true)
        state.selectedHitID = plain.id
        XCTAssertFalse(state.followsPlayback)
        state.setFollowsPlayback(true)
        XCTAssertFalse(state.followsPlayback)
        XCTAssertNil(state.previewTimeline)
        XCTAssertEqual(state.selectedHit?.snapshot.plainLines, ["Untimed"])
    }

    func testFollowTimelineRejectsEmptyMalformedAndUntimedLyrics() {
        var hit = makeHit(id: "candidate")
        let invalidTimelines: [[LyricLine]] = [
            [], [LyricLine(time: 0, text: " ")], [LyricLine(time: .nan, text: "Invalid")],
            [LyricLine(time: 3, text: "Later"), LyricLine(time: 1, text: "Earlier")]
        ]
        for lines in invalidTimelines {
            hit.snapshot.lines = lines
            XCTAssertNil(LyricsSearchPreviewTimeline(hit))
        }
        hit.snapshot = LyricsSnapshot(availability: .instrumental, lines: [LyricLine(time: 1, text: "Intro")])
        XCTAssertNil(LyricsSearchPreviewTimeline(hit))
    }

    func testFollowTracksPausesResumeAndSeeksWithoutPollingBetweenLines() throws {
        var hit = makeHit(id: "candidate")
        let times: [TimeInterval] = [3, 12, 20, 20, 42, 75]
        hit.snapshot.lines = times.map { LyricLine(time: $0, text: "Verse") }
        let timeline = try XCTUnwrap(LyricsSearchPreviewTimeline(hit))
        let start = Date(timeIntervalSinceReferenceDate: 500)
        var clock = PlaybackClock(sampledPosition: 2, sampledAt: start, isPlaying: true, duration: 70)
        let intro = timeline.step(for: clock, at: start)
        XCTAssertNil(intro.activeIndex)
        XCTAssertEqual(intro.scrollTarget, 0)
        XCTAssertEqual(intro.nextDelay, 1)
        let boundary = timeline.step(for: clock, at: start.addingTimeInterval(18))
        XCTAssertEqual(boundary.activeIndex, 3)
        XCTAssertEqual(boundary.nextDelay, 22)

        clock.setPlaying(false, at: start.addingTimeInterval(19))
        let paused = timeline.step(for: clock, at: start.addingTimeInterval(50))
        XCTAssertEqual(paused.activeIndex, 3)
        XCTAssertNil(paused.nextDelay)
        clock.seek(to: 5, at: start.addingTimeInterval(51))
        XCTAssertEqual(timeline.step(for: clock, at: start.addingTimeInterval(52)).activeIndex, 0)
        clock.setPlaying(true, at: start.addingTimeInterval(53))
        XCTAssertEqual(timeline.step(for: clock, at: start.addingTimeInterval(55)).nextDelay, 5)
        clock.seek(to: 50, at: start.addingTimeInterval(56))
        let outro = timeline.step(for: clock, at: start.addingTimeInterval(56))
        XCTAssertEqual(outro.activeIndex, 4)
        XCTAssertNil(outro.nextDelay, "A candidate timestamp beyond the track end is unreachable.")
    }

    @MainActor
    func testFollowReadsRawClockWithoutApplyingLyricsOrOffsets() async throws {
        var track = makeTrack(id: "current", name: "Song")
        track.isPlaying = false
        track.position = 6
        let snapshot = NowPlayingSnapshot(availability: .ready, track: track, source: .spotify)
        let current = LyricsSnapshot(availability: .plain, plainLines: ["Original"])
        let pins = PinnedLyricsStore.ephemeral()
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(preferredLanguage: L10n.current, lyricOffsetSeconds: 2))
        let model = AppModel(
            store: store, lyricsService: LyricsService(pinnedLyricsStore: pins),
            trackOffsetStore: .ephemeral(), tapSyncStore: .ephemeral(),
            lyricsSnapshotOverride: { _ in current }, nowPlayingSnapshotOverride: { snapshot },
            artworkImageOverride: { _, _ in nil }, rendersOverlay: false
        )
        defer { model.stop() }
        model.lastTrackKey = "ready|\(TrackIdentity(track: snapshot.track).storageKey)"
        await model.tick()
        model.lyrics = current
        model.nudgeTrackAutoOffset(by: 0.5)
        model.prepareLyricsSearch()
        var hit = makeHit(id: "candidate")
        hit.snapshot.lines = [LyricLine(time: 5, text: "First"), LyricLine(time: 7, text: "Second")]
        let search = model.lyricsSearch
        search.hits = [hit]
        search.selectedHitID = hit.id
        search.setFollowsPlayback(true)
        let clock = try XCTUnwrap(model.lyricsSearchPreviewClock)
        XCTAssertEqual(clock.position(), 6)
        XCTAssertEqual(search.previewTimeline?.step(for: clock).activeIndex, 0)
        XCTAssertEqual(model.effectiveLyricOffsetSeconds, 2.5)
        XCTAssertEqual(model.lyrics, current)
        XCTAssertEqual(model.nowPlaying, snapshot)
        XCTAssertNil(pins.snapshot(for: snapshot.track))
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track, source: .appleMusic)
        XCTAssertNil(model.lyricsSearchPreviewClock)
    }

    @MainActor
    func testPreviewDurationDifferenceRequiresValidDurations() {
        var hit = makeHit(id: "preview")
        XCTAssertEqual(LyricsSearchPreviewView(hit: hit, trackDuration: 170).durationDifference, 10)
        XCTAssertNil(LyricsSearchPreviewView(hit: hit, trackDuration: nil).durationDifference)
        hit.duration = .nan
        XCTAssertNil(LyricsSearchPreviewView(hit: hit, trackDuration: 170).durationDifference)
    }

    @MainActor
    func testChangedQueryClearsSearchingWhenOriginalRequestFinishes() async {
        let requests = SearchRequestGate()
        let state = LyricsSearchState()
        state.query = "first query"

        state.run(search: { query in
            await requests.results(for: query)
        })
        await requests.waitUntilStarted("first query")

        state.query = "changed query"
        await requests.complete("first query")

        await waitUntil { !state.isSearching }
        XCTAssertFalse(state.isSearching)
        XCTAssertTrue(state.hits.isEmpty)
    }

    @MainActor
    func testOlderRequestCannotClearNewerSearchState() async {
        let requests = SearchRequestGate()
        let state = LyricsSearchState()
        state.query = "first query"
        state.run(search: { query in
            await requests.results(for: query)
        })
        await requests.waitUntilStarted("first query")

        state.query = "second query"
        state.run(search: { query in
            await requests.results(for: query)
        })
        await requests.waitUntilStarted("second query")

        await requests.complete("first query")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(state.isSearching)

        await requests.complete("second query")
        await waitUntil { !state.isSearching }
        XCTAssertFalse(state.isSearching)
    }

    @MainActor
    func testTrackChangeInvalidatesOldResultsAndRetargetsSearch() {
        let state = LyricsSearchState()
        let oldTrack = makeTrack(id: "old", name: "Old Song")
        let newTrack = makeTrack(id: "new", name: "New Song")
        state.prepare(for: oldTrack, trackKey: "old-key")
        state.hits = [makeHit(id: "old-hit")]

        state.trackDidChange(to: newTrack, trackKey: "new-key")

        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.targetTrackKey, "new-key")
        XCTAssertEqual(state.query, "Artist New Song")
        XCTAssertTrue(state.hits.isEmpty)
        XCTAssertEqual(state.error, L10n.t("search.track_changed"))
        XCTAssertFalse(state.canApply(to: "old-key"))
        XCTAssertTrue(state.canApply(to: "new-key"))
    }

    @MainActor
    func testClosingSearchClearsTargetIdentity() {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song-key")

        state.stop()

        XCTAssertFalse(state.isActive)
        XCTAssertNil(state.targetTrackKey)
        XCTAssertFalse(state.canApply(to: "song-key"))
    }

    @MainActor
    func testFiltersCombineLocallyAndClearHiddenSelection() async {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song")
        var plain = makeHit(id: "plain")
        plain.hasSynced = false
        plain.snapshot = LyricsSnapshot(availability: .plain, plainLines: ["plain line"])
        plain.sourceLabel = "LRCLIB"
        var synced = makeHit(id: "synced")
        synced.sourceLabel = "NetEase"
        var calls = 0
        state.run(search: { _ in
            calls += 1
            return [plain, synced]
        })
        await waitUntil { !state.isSearching }
        state.selectedHitID = plain.id

        state.syncedOnly = true
        XCTAssertEqual(state.visibleHits.map(\.id), ["synced"])
        XCTAssertNil(state.selectedHitID)
        XCTAssertNil(state.selectedHit)
        XCTAssertFalse(state.canApply(plain, to: "song"))

        state.sourceFilter = "LRCLIB"
        XCTAssertTrue(state.visibleHits.isEmpty)
        XCTAssertEqual(state.resultsState, .noMatchingFilters)
        XCTAssertEqual(calls, 1, "Changing filters must not request the providers again")

        state.clearFilters()
        XCTAssertEqual(state.visibleHits.map(\.id), ["plain", "synced"])
        XCTAssertEqual(state.resultsState, .results)
        XCTAssertNil(state.selectedHitID, "Clearing filters must not restore an old selection")
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testDurationSortKeepsTiesStableAndMissingOrInvalidDurationsLast() {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song")
        let durations: [Double?] = [nil, 183, 177, .nan, 181, -1, 180]
        state.hits = durations.enumerated().map { index, duration in
            var hit = makeHit(id: "hit-\(index)")
            hit.duration = duration
            return hit
        }
        state.sortOrder = .closestDuration
        XCTAssertEqual(state.visibleHits.map(\.id), [
            "hit-6", "hit-4", "hit-1", "hit-2", "hit-0", "hit-3", "hit-5"
        ])
        state.sortOrder = .providerOrder
        XCTAssertEqual(state.visibleHits.map(\.id), [
            "hit-0", "hit-1", "hit-2", "hit-3", "hit-4", "hit-5", "hit-6"
        ])
    }

    @MainActor
    func testEmptyStatesDistinguishUnsearchedNoMatchesAndFailures() async {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song")
        XCTAssertEqual(state.resultsState, .notStarted)
        state.run(search: { _ in [] })
        await waitUntil { !state.isSearching }
        XCTAssertEqual(state.resultsState, .noResults)
        XCTAssertNil(state.error, "An empty result set is not a request error")

        state.run(search: { _ in throw URLError(.notConnectedToInternet) })
        await waitUntil { !state.isSearching }
        XCTAssertEqual(state.resultsState, .failed)
        XCTAssertNotNil(state.error)
    }

    @MainActor
    func testTrackChangeRejectsOutstandingSearchEvenWhenNewQueryIsIdentical() async {
        let requests = SearchRequestGate()
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "old", name: "Song"), trackKey: "old")
        let query = state.query
        state.run(search: { await requests.results(for: $0) })
        await requests.waitUntilStarted(query)
        state.trackDidChange(to: makeTrack(id: "new", name: "Song"), trackKey: "new")
        let oldHit = makeHit(id: "old-hit")
        await requests.complete(query, with: [oldHit])
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(state.hits.isEmpty)
        XCTAssertEqual(state.resultsState, .notStarted)
        XCTAssertFalse(state.canApply(oldHit, to: "new"))
    }

    @MainActor
    func testApplyRejectsHitWithReusedIDButDifferentSnapshot() {
        let state = LyricsSearchState()
        state.prepare(for: makeTrack(id: "song", name: "Song"), trackKey: "song")
        let hit = makeHit(id: "same-id")
        state.hits = [hit]
        state.selectedHitID = hit.id
        var staleHit = hit
        staleHit.snapshot.lines = [LyricLine(time: 10, text: "old body")]
        XCTAssertTrue(state.canApply(hit, to: "song"))
        XCTAssertFalse(state.canApply(staleHit, to: "song"))
        XCTAssertFalse(state.canApply(hit, to: "other-song"))
        state.sourceFilter = "unrelated-source"
        state.selectedHitID = hit.id
        XCTAssertNil(state.selectedHit)
        XCTAssertFalse(state.canApply(hit, to: "song"))
    }

    private func makeTrack(id: String, name: String) -> Track {
        Track(
            id: id,
            name: name,
            artist: "Artist",
            album: "Album",
            duration: 180,
            position: 0,
            isPlaying: true
        )
    }

    private func makeHit(id: String) -> LyricsSearchHit {
        LyricsSearchHit(
            id: id,
            trackName: "Song",
            artistName: "Artist",
            duration: 180,
            hasSynced: true,
            sourceLabel: "test",
            snapshot: LyricsSnapshot(
                availability: .synced,
                lines: [LyricLine(time: 1, text: "line")]
            )
        )
    }

    @MainActor
    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<1_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition did not become true", file: file, line: line)
    }
}

private actor SearchRequestGate {
    private var started = Set<String>()
    private var continuations: [String: CheckedContinuation<[LyricsSearchHit], Never>] = [:]

    func results(for query: String) async -> [LyricsSearchHit] {
        started.insert(query)
        return await withCheckedContinuation { continuation in
            continuations[query] = continuation
        }
    }

    func waitUntilStarted(_ query: String) async {
        while !started.contains(query) {
            await Task.yield()
        }
    }

    func complete(_ query: String, with hits: [LyricsSearchHit] = []) {
        continuations.removeValue(forKey: query)?.resume(returning: hits)
    }
}
