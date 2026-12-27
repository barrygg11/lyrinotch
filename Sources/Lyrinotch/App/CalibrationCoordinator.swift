import Foundation
import Observation
import LyrinotchCore

/// Owns per-track timing and the lifetime of microphone consent. The host owns
/// playback and lyric loading. Asynchronous callbacks always read a fresh snapshot.
@MainActor
@Observable
final class CalibrationCoordinator {
    struct Playback {
        let track: Track
        let lyrics: LyricsSnapshot
        let clock: PlaybackClock
        let automatic: Bool
        let globalOffset: TimeInterval

        var isPlaying: Bool { track.isPlaying || clock.isPlaying }
        var offsetKey: String { TrackLyricOffsetStore.trackKey(for: track) }
        var fingerprint: String? { lyrics.timelineFingerprint(duration: track.duration) }
    }

    /// Each capture and the evidence used to confirm it must refer to the same
    /// recording, timed lyrics and input/output pair.
    private struct Target: Equatable {
        let key: String
        let fingerprint: String
        let route: String
    }

    private struct Evidence {
        let target: Target
        var attempts = 0
        var pending: LyricCalibrationSample?

        var canRetry: Bool {
            LyricCalibrationPolicy.allowsAnotherAttempt(afterStartedAttempts: attempts)
        }
    }

    private enum SyncState {
        case none, listening, waiting, synced, useManual
    }

    private let calibrator: any LyricOffsetCalibrating
    private let store: TrackLyricOffsetStore
    private let micLikelyUseful: (() -> Bool)?
    private let environment: () -> (route: AudioOutputProbe.Route, identity: String?)
    private let waitForRetry: @MainActor (TimeInterval) async throws -> Void

    /// The host returns nil while the player is unavailable or quitting.
    @ObservationIgnored var playback: () -> Playback? = { nil }
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private var succeededKeys = Set<String>()
    @ObservationIgnored private var capture: Target?
    @ObservationIgnored private var evidence: Evidence?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// An explicit request awaiting lyrics is scoped to the host's player key.
    /// Permission to retry is scoped separately to the current offset key.
    @ObservationIgnored private var waitingForLyricsKey: String?
    @ObservationIgnored private var manualRetryKey: String?

    private(set) var statusText: String?
    private(set) var currentOffset: TrackLyricOffsetEntry?
    private var syncState: SyncState = .none

    init(
        calibrator: any LyricOffsetCalibrating,
        store: TrackLyricOffsetStore,
        micLikelyUseful: (() -> Bool)?,
        environment: @escaping () -> (route: AudioOutputProbe.Route, identity: String?),
        waitForRetry: @escaping @MainActor (TimeInterval) async throws -> Void
    ) {
        self.calibrator = calibrator
        self.store = store
        self.micLikelyUseful = micLikelyUseful
        self.environment = environment
        self.waitForRetry = waitForRetry
        calibrator.onStateChange = { [weak self] state in
            self?.handle(state)
        }
    }

    var syncSummaryText: String? {
        switch syncState {
        case .none:
            return nil
        case .listening:
            return L10n.t("island.sync_listening")
        case .waiting:
            return L10n.t("island.sync_waiting")
        case .useManual:
            return L10n.t("island.sync_use_manual")
        case .synced:
            guard let entry = currentOffset else { return L10n.t("island.sync_ok") }
            switch entry.source {
            case "auto":
                return L10n.t("island.sync_confidence", Int((entry.confidence * 100).rounded()))
            case "manual", "tap":
                return L10n.t("island.sync_manual")
            default:
                return L10n.t("island.sync_ok")
            }
        }
    }

    static func usableTimes(in lyrics: LyricsSnapshot) -> [TimeInterval] {
        let times = lyrics.lines.compactMap { line -> TimeInterval? in
            guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  line.time.isFinite, line.time >= 0 else { return nil }
            return line.time
        }
        return LyricOffsetAligner.distinctSingingPointTimes(from: times)
    }

    // MARK: - Playback and timeline events

    func stop() {
        cancelMeasurement()
        waitingForLyricsKey = nil
    }

    func trackDidChange() {
        stop()
        statusText = nil
        syncState = .none
        // A track ID alone cannot validate timing. Wait for its exact timeline.
        currentOffset = nil
    }

    func reset(clearStoredOffsets: Bool) {
        trackDidChange()
        succeededKeys.removeAll()
        if clearStoredOffsets { store.clearAll() }
    }

    func playbackPaused() {
        guard capture != nil || retryTask != nil || hasManualRequest else { return }
        stopCapture()
        endForPause()
    }

    func checkAudioRoute(for track: Track) {
        // A first pass has no saved offset. Retire its permission request,
        // capture or confirmation timer independently of the stored correction.
        let pendingRoute = capture != nil || retryTask != nil ? evidence?.target.route : nil
        let savedRoute = currentOffset?.source == "auto" ? currentOffset?.audioRoute : nil
        guard pendingRoute != nil || savedRoute != nil else { return }
        let route = environment().identity
        if let pendingRoute, pendingRoute != route {
            stopCapture()
            endForRouteChange()
        }
        if let savedRoute, savedRoute != route {
            cancelMeasurement()
            removeOffset(for: TrackLyricOffsetStore.trackKey(for: track))
        }
    }

    /// A pending explicit fetch may finish on a new timeline, but its first
    /// capture cannot inherit evidence or retry permission from the old one.
    func lyricsLoaded(_ lyrics: LyricsSnapshot, replacing previous: LyricsSnapshot, for track: Track) {
        let key = TrackLyricOffsetStore.trackKey(for: track)
        let fingerprint = lyrics.timelineFingerprint(duration: track.duration)
        if fingerprint != previous.timelineFingerprint(duration: track.duration) {
            cancelMeasurement()
            succeededKeys.remove(key)
        }
        reloadOffset(for: key, fingerprint: fingerprint)
    }

    func lyricsSelected(_ lyrics: LyricsSnapshot, for track: Track) {
        let key = TrackLyricOffsetStore.trackKey(for: track)
        stop()
        succeededKeys.remove(key)
        reloadOffset(for: key, fingerprint: lyrics.timelineFingerprint(duration: track.duration))
    }

    func timelineEdited(_ lyrics: LyricsSnapshot, replacing previous: LyricsSnapshot, for track: Track) {
        if let fingerprint = previous.timelineFingerprint(duration: track.duration),
           fingerprint == lyrics.timelineFingerprint(duration: track.duration) { return }
        stop()
        removeOffset(for: TrackLyricOffsetStore.trackKey(for: track))
        statusText = nil
    }

    func cancelLyricsRequest() {
        guard waitingForLyricsKey != nil else { return }
        endRetries()
        statusText = nil
        syncState = .none
    }

    func lyricsFetchLostPlayback(for key: String) {
        guard waitingForLyricsKey == key else { return }
        endRetries()
        useManual(L10n.t("offset_cal.need_playing"))
        onChange()
    }

    func lyricsFetchChangedTrack(for key: String) {
        guard waitingForLyricsKey == key else { return }
        cancelLyricsRequest()
        onChange()
    }

    func lyricsFetchCompleted(for key: String) {
        let requested = waitingForLyricsKey == key
        if requested { waitingForLyricsKey = nil }
        guard let playback = playback() else { return }
        start(playback, requestedByUser: requested)
    }

    func startIfEnabled() {
        guard let playback = playback() else { return }
        start(playback, requestedByUser: false)
    }

    var hasManualRequest: Bool {
        manualRetryKey != nil || waitingForLyricsKey != nil
    }

    func disable() {
        stop()
        statusText = nil
        syncState = .none
        onChange()
    }

    // MARK: - User actions

    func recalibrate(trackKey: String, loadLyrics: (Track) -> Void) {
        guard let playback = readyPlayback() else { return }
        let key = playback.offsetKey
        // Keep a previously confirmed correction until a new result is accepted.
        reloadOffset(for: key, fingerprint: playback.fingerprint)
        stop()
        succeededKeys.remove(key)
        manualRetryKey = key
        defer { onChange() }
        guard playback.isPlaying else {
            endForPause()
            return
        }
        guard playback.lyrics.availability == .synced else {
            statusText = L10n.t("offset_cal.waiting_lyrics")
            syncState = .waiting
            waitingForLyricsKey = trackKey
            loadLyrics(playback.track)
            return
        }
        start(playback, requestedByUser: true)
    }

    /// Retire stale evidence and any explicit request, retaining the last
    /// confirmed per-song correction until a replacement is available.
    func cancelForTimingEdit() {
        let wasPending = syncState == .listening || syncState == .waiting || waitingForLyricsKey != nil
        stop()
        if wasPending {
            statusText = nil
            syncState = currentOffset == nil ? .none : .synced
        }
    }

    func clearOffset() {
        guard let playback = readyPlayback() else { return }
        cancelForTimingEdit()
        removeOffset(for: playback.offsetKey)
        statusText = L10n.t("offset_cal.cleared")
        onChange()
    }

    func nudgeOffset(by seconds: TimeInterval) {
        guard let playback = readyPlayback() else { return }
        let next = (currentOffset?.offsetSeconds ?? 0) + seconds
        saveManualOffset(next, source: "manual", playback: playback)
    }

    func alignToNextLine() {
        guard let playback = readyPlayback() else { return }
        guard playback.lyrics.availability == .synced || playback.lyrics.availability == .plain else {
            statusText = L10n.t("offset_cal.skip_few_lines")
            return
        }
        let lines = playback.lyrics.displayLines(duration: playback.track.duration)
        let position = playback.clock.position()
        let active = position + playback.globalOffset + (currentOffset?.offsetSeconds ?? 0)
        // Prefer the upcoming line, falling back to the current one.
        let target = lines.first {
            $0.time > active + 0.05 && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? lines.last {
            $0.time <= active && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard let target else {
            statusText = L10n.t("offset_cal.skip_few_lines")
            return
        }
        saveManualOffset(target.time - position - playback.globalOffset, source: "tap", playback: playback)
    }

    private func readyPlayback() -> Playback? {
        guard let playback = playback() else {
            statusText = L10n.t("offset_cal.need_playing")
            return nil
        }
        return playback
    }

    private func saveManualOffset(_ seconds: TimeInterval, source: String, playback: Playback) {
        guard let fingerprint = playback.fingerprint else {
            statusText = L10n.t("offset_cal.skip_few_lines")
            return
        }
        cancelForTimingEdit()
        let entry = TrackLyricOffsetEntry(
            offsetSeconds: seconds, confidence: 1, source: source, lyricsFingerprint: fingerprint
        )
        save(entry, for: playback.offsetKey)
        let value = String(format: "%+.1f", entry.offsetSeconds)
        statusText = source == "tap"
            ? L10n.t("offset_cal.success", value, 100)
            : L10n.t("offset_cal.track_offset", value)
        onChange()
    }

    // MARK: - Stored offsets

    private func save(_ entry: TrackLyricOffsetEntry, for key: String) {
        succeededKeys.insert(key)
        store.set(entry, forTrackKey: key)
        currentOffset = entry
        syncState = .synced
    }

    private func removeOffset(for key: String) {
        succeededKeys.remove(key)
        store.remove(forTrackKey: key)
        currentOffset = nil
        syncState = .none
    }

    private func reloadOffset(for key: String, fingerprint: String?) {
        guard let fingerprint, let entry = store.offset(forTrackKey: key) else {
            currentOffset = nil
            syncState = .none
            return
        }
        let route = entry.source == "auto" ? environment().identity : nil
        _ = restore(entry, for: key, fingerprint: fingerprint, route: route)
    }

    private func restore(
        _ entry: TrackLyricOffsetEntry, for key: String, fingerprint: String, route: String?
    ) -> Bool {
        guard LyricCalibrationPolicy.acceptsStoredOffset(
            entry, lyricsFingerprint: fingerprint, audioRoute: route
        ) else {
            removeOffset(for: key)
            return false
        }
        currentOffset = entry
        if entry.source == "auto" { succeededKeys.insert(key) }
        syncState = .synced
        return true
    }

    // MARK: - Microphone admission

    /// A retry bypasses a saved offset, but must still match the device that
    /// produced its evidence. Resume and preference changes never force a pass.
    private func start(_ playback: Playback, requestedByUser: Bool, retry: Target? = nil) {
        guard playback.automatic || requestedByUser else { return }
        let forced = requestedByUser || retry != nil
        guard playback.isPlaying else {
            if requestedByUser { endForPause() }
            return
        }
        let lyrics = playback.lyrics
        guard lyrics.source != TapSyncProject.outputSource else {
            if requestedByUser {
                endRetries()
                syncState = .synced
                statusText = L10n.t("offset_cal.manual_timeline")
            }
            return
        }
        guard lyrics.availability == .synced else {
            if requestedByUser {
                endRetries()
                useManual(L10n.t("offset_cal.no_timed_lyrics"))
            }
            return
        }
        guard let fingerprint = playback.fingerprint else {
            if requestedByUser {
                endRetries()
                useManual(L10n.t("offset_cal.too_few_timed_lines", Self.usableTimes(in: lyrics).count))
            }
            return
        }
        let key = playback.offsetKey
        let output = environment()
        if let retry, retry.route != output.identity {
            endForRouteChange()
            return
        }
        if !forced {
            if let stored = store.offset(forTrackKey: key),
               restore(stored, for: key, fingerprint: fingerprint, route: output.identity) {
                return
            }
            if succeededKeys.contains(key) { return }
        }
        switch calibrator.state {
        case .listening, .waitingForLyrics, .requestingPermission:
            if requestedByUser { syncState = .waiting }
            return
        default:
            break
        }
        let times = Self.usableTimes(in: lyrics)
        guard times.count >= 3 else {
            if requestedByUser {
                endRetries()
                useManual(L10n.t("offset_cal.too_few_timed_lines", times.count))
            }
            return
        }
        guard micLikelyUseful?() != false, output.route == .speakers else {
            if requestedByUser { endRetries() }
            useManual(L10n.t("offset_cal.skip_headphones"))
            return
        }
        guard let route = output.identity else {
            endRetries()
            useManual(L10n.t("offset_cal.unknown_microphone"))
            return
        }
        guard !calibrator.microphoneAccessDenied else {
            endRetries()
            useManual(L10n.t("offset_cal.mic_denied"))
            return
        }

        let target = Target(key: key, fingerprint: fingerprint, route: route)
        if evidence?.target != target {
            evidence = Evidence(target: target)
            if manualRetryKey != key { manualRetryKey = nil }
        }
        guard evidence?.canRetry == true else {
            finishAttempts(for: key)
            return
        }
        capture = target
        evidence?.attempts += 1
        calibrator.start(
            lyricTimes: times,
            position: { [weak self] in self?.playback()?.clock.position() ?? 0 },
            isPlaying: { [weak self] in self?.playback()?.clock.isPlaying ?? false },
            isRouteCurrent: { [weak self] in
                guard let current = self?.environment() else { return false }
                return current.route == .speakers && current.identity == route
            },
            // The bounded maximum accommodates tracks with sparse onsets.
            duration: 18,
            currentTotalOffset: playback.globalOffset + (currentOffset?.offsetSeconds ?? 0)
        )
    }

    private func handle(_ state: LyricOffsetCalibrator.State) {
        guard let target = capture else { return }
        switch state {
        case .idle:
            return
        case .requestingPermission:
            syncState = .waiting
            statusText = L10n.t("offset_cal.requesting")
        case .waitingForLyrics:
            syncState = .waiting
            statusText = L10n.t("offset_cal.waiting_lyrics")
        case .listening(let progress):
            syncState = .listening
            statusText = L10n.t("offset_cal.listening", Int((progress * 100).rounded()))
        case .succeeded(let offset, let confidence):
            capture = nil
            handleSample(.init(totalOffset: offset, confidence: confidence), for: target)
        case .paused:
            AppDiagnostics.shared.recordCalibration(outcome: "skipped")
            endForPause()
        case .permissionDenied:
            AppDiagnostics.shared.recordCalibration(outcome: "failed")
            capture = nil
            endRetries()
            useManual(L10n.t("offset_cal.mic_denied"))
        case .routeChanged:
            AppDiagnostics.shared.recordCalibration(outcome: "skipped")
            endForRouteChange()
        case .failed(let message):
            AppDiagnostics.shared.recordCalibration(outcome: "failed")
            capture = nil
            useManual(message)
            scheduleRetry(for: target, after: 20)
        case .skipped(let message):
            AppDiagnostics.shared.recordCalibration(outcome: "skipped")
            capture = nil
            useManual(message)
            scheduleRetry(for: target, after: 18)
        }
    }

    private func handleSample(_ sample: LyricCalibrationSample, for target: Target) {
        guard environment().identity == target.route else {
            endForRouteChange()
            return
        }
        guard let playback = playback(), playback.offsetKey == target.key,
              let fingerprint = playback.fingerprint else {
            endRetries()
            evidence = nil
            useManual(L10n.t("offset_cal.use_manual"))
            onChange()
            return
        }
        guard evidence?.target == target, fingerprint == target.fingerprint else {
            // A new timeline can be measured afresh, never confirmed by an
            // observation from different lyrics.
            guard playback.lyrics.availability == .synced, playback.isPlaying,
                  playback.automatic || manualRetryKey == target.key else {
                endRetries()
                evidence = nil
                useManual(L10n.t("offset_cal.use_manual"))
                onChange()
                return
            }
            let updated = Target(key: target.key, fingerprint: fingerprint, route: target.route)
            evidence = Evidence(target: updated)
            syncState = .waiting
            statusText = nil
            onChange()
            scheduleRetry(for: updated, after: 1)
            return
        }

        switch LyricCalibrationPolicy.evaluate(previous: evidence?.pending, new: sample) {
        case .apply(let accepted):
            AppDiagnostics.shared.recordCalibration(outcome: "applied", confidence: accepted.confidence)
            let residual = LyricCalibrationPolicy.trackResidual(
                measuredTotalOffset: accepted.totalOffset, globalOffset: playback.globalOffset
            )
            endRetries()
            let entry = TrackLyricOffsetEntry(
                offsetSeconds: residual, confidence: accepted.confidence, source: "auto",
                lyricsFingerprint: target.fingerprint, audioRoute: target.route
            )
            save(entry, for: target.key)
            statusText = L10n.t(
                "offset_cal.success",
                String(format: "%+.1f", residual),
                Int((accepted.confidence * 100).rounded())
            )
            onChange()
        case .waitForConfirmation(let pending):
            AppDiagnostics.shared.recordCalibration(outcome: "confirming", confidence: pending.confidence)
            evidence?.pending = pending
            syncState = .waiting
            statusText = L10n.t(
                "offset_cal.confirming",
                String(format: "%+.1f", pending.totalOffset),
                Int((pending.confidence * 100).rounded())
            )
            scheduleRetry(for: target, after: 8)
        case .reject:
            AppDiagnostics.shared.recordCalibration(outcome: "rejected", confidence: sample.confidence)
            useManual(L10n.t("offset_cal.weak_ignored", Int((sample.confidence * 100).rounded())))
            scheduleRetry(for: target, after: 18)
        }
    }

    // MARK: - Retry and cancellation

    private func scheduleRetry(for target: Target, after seconds: TimeInterval) {
        retryTask?.cancel()
        guard evidence?.target == target, evidence?.canRetry == true else {
            finishAttempts(for: target.key)
            return
        }
        retryTask = Task { [weak self, waitForRetry] in
            guard !Task.isCancelled else { return }
            do {
                try await waitForRetry(seconds)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.evidence?.target == target else { return }
            self.retryTask = nil
            guard let playback = self.playback(), playback.offsetKey == target.key,
                  !self.succeededKeys.contains(target.key) else { return }
            guard self.evidence?.canRetry == true else {
                self.finishAttempts(for: target.key)
                return
            }
            self.start(playback, requestedByUser: self.manualRetryKey == target.key, retry: target)
        }
    }

    private func stopCapture() {
        capture = nil
        switch calibrator.state {
        case .listening, .waitingForLyrics, .requestingPermission:
            calibrator.stop()
        default:
            break
        }
    }

    private func cancelMeasurement() {
        stopCapture()
        retryTask?.cancel()
        retryTask = nil
        manualRetryKey = nil
        evidence = nil
    }

    /// End consent for this request. Retain the attempt count across pauses so
    /// repeated resumes cannot bypass the bounded automatic capture limit.
    private func endRetries() {
        retryTask?.cancel()
        retryTask = nil
        evidence?.pending = nil
        manualRetryKey = nil
        waitingForLyricsKey = nil
    }

    private func finishAttempts(for key: String) {
        endRetries()
        useManual(store.offset(forTrackKey: key) != nil
            ? L10n.t("offset_cal.kept_existing")
            : L10n.t("offset_cal.use_manual"))
    }

    private func endForPause() {
        capture = nil
        endRetries()
        useManual(L10n.t("offset_cal.skip_paused"))
    }

    private func endForRouteChange() {
        capture = nil
        endRetries()
        evidence = nil
        useManual(L10n.t("offset_cal.route_changed"))
    }

    private func useManual(_ message: String) {
        syncState = .useManual
        statusText = message
    }
}
