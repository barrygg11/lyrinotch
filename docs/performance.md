# Playback, storage and overlay performance

The display scheduler now waits for the next lyric boundary while collapsed. During an intro or an empty timed line, it also schedules the next visible countdown change. Expanded progress retains a 50 ms interval. Paused/hidden overlays have no display timer, and hidden equalizer animations pause. Player polling runs independently of these timers.

Unchanged collapsed content is not republished to SwiftUI when a player poll only advances position. A seek, new lyrics, artwork, translation, settings change, expansion, or countdown change still updates the view. The visible equalizer retains its own animation; a reduction in display timer firings does not mean all rendering has stopped.

## Where work starts and stops

`AppModel` connects player and lyric snapshots to user actions. Its five coordinators live in [Sources/Lyrinotch/App](../Sources/Lyrinotch/App).

| Coordinator | Responsibility | When work ends |
| --- | --- | --- |
| Playback | Player notifications, fallback checks and snapshot reads | Stopping a session removes observers and invalidates outstanding wakeups. |
| Lyrics | Background lookups, matching Tap Sync projects and ordered saves | Navigation cancels publication of the previous lookup. Saves retain their captured song and drain on quit. |
| Calibration | Microphone capture, retries, timing evidence and per-track offsets | A change of track, timeline, or audio route invalidates mismatched evidence. Pausing ends manual consent. |
| Translation | Current translation and next distinct line | Hiding both windows, revoking permission, or changing the timeline or target cancels pending work. |
| Overlay | Shared display timeline, window updates and one-shot display timer | A hidden or paused presentation has no display timer. |

## Player polling in 1.2.0

Spotify and Apple Music state changes, app launches, exits, and system wake can advance a scheduled check. Notifications only prompt a new read. The app ignores their playback payload. A 100 ms settling period and a 500 ms minimum interval between notification-driven reads limit bursts. A change arriving during a read schedules at most one follow-up.

The default fallback schedule below assumes no notifications, instantaneous reads, and an unchanged player state. The counts include the initial check and exclude the one at 60 seconds. `PlaybackCoordinatorTests` advances a virtual clock to check these budgets.

| State | Fallback intervals | Checks per minute in 1.1.2 | Checks during the first minute in 1.2.0 |
| --- | --- | ---: | ---: |
| Playing | 800 ms | 75 | 75 |
| Paused | 1.5, 3, then 6 s | 40 | 12 |
| No track or sustained error | 2.5, 5, then 10 s | 24 | 8 |
| Neither player running | 2.5, 5, 10, 20, then 30 s | 24 | 5 |

The app checks local processes before starting a player script. With neither player running, these checks launch zero AppleScript processes. With one player running, even a paused or slow player only requires that player's script. When both are running, the existing player preference and fallback rules apply. A missed notification can delay an update until the next fallback check. These are scheduling counts, not battery measurements.

## Saved lyrics and automatic lookups in 1.2.0

Manual selections live in per-song records with an ordered index of up to 100 identities. A cached entry serves repeat reads. Writes through another store in the same process invalidate that entry. Direct external edits to UserDefaults are only guaranteed to be read after relaunch. A write to the most recently edited song only replaces its record. The first access migrates the legacy dictionary. Recovery merges coexisting copies by update time and rebuilds a missing index from the records. Earlier versions cannot read the new format.

A local Swift benchmark compiled with `-O -whole-module-optimization -num-threads 1` used 100 synthetic songs with 60 lines each and an in-memory UserDefaults substitute. It replaced the first line of the most recent song 15 times with a new timestamp and fixed text, with each call writing immediately. Values are the last encoded payload size and median synchronous call time. These measurements exclude disk I/O, UI work and pending-write coalescing.

| Version | Encoded bytes per update | Median time |
| --- | ---: | ---: |
| 1.1.2 | 283,154 | 18.61 ms |
| 1.2.0 | 2,831 | 0.11 ms |

`PinnedLyricsStoreTests` checks reads and writes independently of elapsed time. `ManualTimelineMutationQueueTests` checks that adjacent pending autosaves of one song coalesce while explicit edits, changes of song, and termination preserve ordering.

The automatic lyrics cache holds up to 128 player-scoped identities. Returning to a cached song reuses its lyrics. Missing results expire after five minutes and errors after 20 seconds by default. Refreshing one track leaves other completed and pending lookups intact. Changing provider preferences invalidates the automatic cache. Manual pins remain authoritative and do not occupy automatic cache entries.

## Repeatable local CPU probe

Run on a quiet desktop with no other Lyrinotch instance. This opt-in test briefly presents the real overlay, using synthetic local lyrics and playback. It does not query a player, translate text, or download lyrics/artwork. It uses ephemeral preferences and does not install an app.

```bash
LYRINOTCH_PROFILE_OVERLAY=1 swift test -c release --filter OverlayPerformanceTests \
  > /tmp/lyrinotch-overlay-profile.log 2>&1
rg 'OVERLAY_PROFILE|Performance since launch' /tmp/lyrinotch-overlay-profile.log
```

Each scenario runs twice with 1 second of warm-up and 5 seconds of steady-state measurement. Compare the same test fixture against the baseline revision in a separate checkout, running builds sequentially. CPU time comes from `getrusage(RUSAGE_SELF)`; average CPU percent is CPU seconds divided by elapsed seconds, multiplied by 100 (one fully used core is 100%). This measures the test process and actual overlay code, excluding WindowServer and child processes. It is a short synthetic comparison, not a measurement of battery drain or normal listening CPU usage.

## Overlay smoke test for 1.2.0

The full test runs of 1.1.2 and 1.2.0 included the opt-in overlay fixture on the same Mac. Both used Debug with coverage, one build job, serial tests and reduced process priority. Each value is the mean of two five-second samples as a percentage of one CPU core.

| Scenario | 1.1.2 | 1.2.0 |
| --- | ---: | ---: |
| Collapsed | 2.98% | 2.86% |
| Expanded | 6.99% | 6.98% |
| Paused | 0.18% | 0.14% |
| Hidden | 0.17% | 0.12% |

The fixture injects a player, so it excludes changes in AppleScript process count and real notification delivery. The samples are short and noisy. Use the virtual-clock tests for scheduling guarantees and a separate listening session for energy measurements. The older Release results below use a different configuration.

## Measured comparison — 2026-09-08

Baseline: `6ad38e0`. Optimized: this working-tree change. Both used the same opt-in fixture and Release configuration on macOS 26.6.2, arm64. Values below are the mean of two 5-second steady-state samples per scenario; 100% means one CPU core.

| Scenario | Baseline average CPU | Optimized average CPU |
| --- | ---: | ---: |
| Collapsed | 106.97% | 11.52% |
| Expanded | 107.15% | 20.38% |
| Paused | 0.96% | 0.34% |
| Hidden | 0.74% | 0.30% |

In this synthetic test process, collapsed average CPU fell by about 89%, and expanded by about 81%. Paused and hidden samples are very small, so their percentages are especially sensitive to short-run noise. These figures do not predict battery-life improvement or the CPU usage of a packaged app playing real music.

An intermediate measurement with lyric scheduling alone left collapsed CPU near the baseline. The remaining work came from the equalizer's continuously evaluated SwiftUI timeline. Moving its animation to Core Animation layers removed that per-frame SwiftUI work; hidden equalizers and the floating card's concealed collapsed equalizer also stop animating.

## Deterministic timer budget

`OverlayUpdatePolicyTests.testOneMinuteDisplayTimerBudget` checks a simulated 60-second timeline with a lyric every 5 seconds:

| Scenario | Previous display timer firings | New display timer firings |
| --- | ---: | ---: |
| Collapsed, playing | 1,200 | 12 |
| Expanded, playing | 1,200 | 1,200 |
| Paused | 1,200 | 0 |
| Hidden | 1,200 | 0 |

These are scheduling counts, not measured watts. Interlude countdowns can add one update per second; player polls and changes from user interaction are separate.

## Real listening sessions

Use **About → Copy diagnostics** to copy local diagnostics. Opening a problem report leaves the clipboard untouched and includes no diagnostics. The performance line includes elapsed time, cumulative process CPU seconds, average CPU percent, display timer firings, and SwiftUI content publications since diagnostics started. It contains no song titles, lyric text, or audio, and counters do not fill the event log.

For a steady-state sample, copy diagnostics before and after a fixed listening interval. Subtract the two CPU/time/counter readings; compute `100 × CPU-seconds delta / elapsed-seconds delta`. Keep song, screen, visibility, expanded state, translation, artwork, and calibration settings consistent. Compare collapsed, expanded, paused, and hidden states separately.

For device energy impact, use Activity Monitor's Energy tab or Instruments on the same Mac over longer intervals. The app counters are CPU/work proxies and do not include GPU, screen brightness, WindowServer, music-player power, or AppleScript child-process CPU.

## Artwork and translation work budgets

Artwork loads in an independent task, so a slow download does not delay player
polling or lyrics completion. Same-track requests share the pending download.
Track changes, stop, and clearing stored data invalidate the UI request; late
results cannot overwrite a newer image, including a replacement for the same
track. Missing artwork retains the existing 60-second retry backoff.

The artwork service uses LRU eviction with both a 24-entry limit and a
24,000,000-byte budget for encoded image data. Images larger than the cache budget
can still be displayed, subject to the existing per-image byte and pixel limits.
This budget excludes decoded images and active downloads. Media requests
use an ephemeral URLSession with HTTP caching disabled.
Clearing the service cache cancels pending downloads and prevents old completions
from restoring cleared entries.

Translation retains the 200 most recently used successful results instead of
clearing every entry when full. While the current lyric is unchanged, display
updates skip the next-line scan; on a new lyric the scan stops at the first
eligible line. Clearing translations also rejects results already in flight.
These are bounded-work changes, not newly measured CPU or energy improvements.

## Tap Sync draft storage

The store caches the active project. A serial background writer merges pending
edits and saves only the changed project and a small index. Normal shutdown
waits for pending writes. The first read splits the legacy dictionary into
per-song records and removes the dictionary after publishing the index.
Older builds cannot read the new records.

In a local Release run with 100 synthetic songs, each with 60 lines and 30
anchors, the median time to save a single project fell from about 24 ms to
0.18 ms. Each sample replaced the last anchor, then timed the store call
through completion of background encoding. These medians cover 11 saves
after warm-up using an in-memory UserDefaults substitute. They exclude
migration, physical disk writes, pinned lyrics and UI rendering.

`TapSyncProjectStoreTests.testHotReadAndEditDoNotLoadOrRewriteUnrelatedProjects`
checks the read and write counts without relying on machine-specific timing.
