# Overlay performance measurement

The display scheduler now waits for the next lyric boundary while collapsed. During an intro or an empty timed line, it also schedules the next visible countdown change. Expanded progress retains a 50 ms interval. Paused/hidden overlays have no display timer, and hidden equalizer animations pause. Player polling remains independent (800 ms playing, at least 1.5 s paused / 2.5 s idle).

Unchanged collapsed content is not republished to SwiftUI when a player poll only advances position. A seek, new lyrics, artwork, translation, settings change, expansion, or countdown change still updates the view. The visible equalizer retains its own animation; a reduction in display timer firings does not mean all rendering has stopped.

## Repeatable local CPU probe

Run on a quiet desktop with no other Lyrinotch instance. This opt-in test briefly presents the real overlay, using synthetic local lyrics and playback. It does not query a player, translate text, or download lyrics/artwork. It uses ephemeral preferences and does not install an app.

```bash
LYRINOTCH_PROFILE_OVERLAY=1 swift test -c release --filter OverlayPerformanceTests \
  > /tmp/lyrinotch-overlay-profile.log 2>&1
rg 'OVERLAY_PROFILE|Performance since launch' /tmp/lyrinotch-overlay-profile.log
```

Each scenario runs twice with 1 second of warm-up and 5 seconds of steady-state measurement. Compare the same test fixture against the baseline revision in a separate checkout, running builds sequentially. CPU time comes from `getrusage(RUSAGE_SELF)`; average CPU percent is CPU seconds divided by elapsed seconds, multiplied by 100 (one fully used core is 100%). This measures the test process and actual overlay code, excluding WindowServer and child processes. It is a short synthetic comparison, not a measurement of battery drain or normal listening CPU usage.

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

Use **About → Report a Problem** to copy the local diagnostics. The performance line includes elapsed time, cumulative process CPU seconds, average CPU percent, display timer firings, and SwiftUI content publications since diagnostics started. It contains no song titles, lyric text, or audio, and counters do not fill the event log.

For a steady-state sample, copy diagnostics before and after a fixed listening interval. Subtract the two CPU/time/counter readings; compute `100 × CPU-seconds delta / elapsed-seconds delta`. Keep song, screen, visibility, expanded state, translation, artwork, and calibration settings consistent. Compare collapsed, expanded, paused, and hidden states separately.

For device energy impact, use Activity Monitor's Energy tab or Instruments on the same Mac over longer intervals. The app counters are CPU/work proxies and do not include GPU, screen brightness, WindowServer, music-player power, or AppleScript child-process CPU.
