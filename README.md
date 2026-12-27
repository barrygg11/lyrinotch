<!-- readme-revision: 7 -->
<!-- source-version: 1.2.0 -->
<!-- source-build: 6 -->

<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="Lyrinotch app icon">
</p>

# Lyrinotch

[English](README.md) | [繁體中文](README.zh-Hant.md) | [简体中文](README.zh-Hans.md) | [日本語](README.ja.md)

<!-- section: overview -->

An unofficial, third-party macOS menu-bar app that keeps synchronized lyrics close to the MacBook notch—or in a floating card on any other display—for Spotify and Apple Music.

> **Lyrinotch is not affiliated with, authorized by, sponsored by, or endorsed by Spotify, Apple, Apple Music, LRCLIB, or any other lyric provider.**

| | |
|---|---|
| **Current source version** | 1.2.0 (build 6) |
| **Platform** | macOS 14+; Apple Silicon recommended |
| **Players** | Spotify desktop app and/or Music.app |
| **Interface languages** | English, Traditional Chinese, Simplified Chinese, Japanese, and Follow System |
| **License** | [MIT](LICENSE) |
| **Repository** | [github.com/barrygg11/lyrinotch](https://github.com/barrygg11/lyrinotch) |

The source-tree version can be newer than the latest downloadable GitHub artifact. Check each item on the [Releases page](https://github.com/barrygg11/lyrinotch/releases) for its version, signing, and notarization status.

### Disclaimer

- Spotify, Apple Music, lyrics, and album artwork remain the property of their respective owners.
- Lyrinotch displays lyrics for personal, on-screen use while you play music you are allowed to access. Do not use it to copy, redistribute, commercially exploit lyrics, or bypass paid access or DRM.
- Online and local lyric sources are independent of Lyrinotch. Availability, song matching, timestamps, and accuracy are not guaranteed.
- The software is provided **“AS IS”**, without warranty, under the [MIT License](LICENSE).
- Product and service names are used only to identify compatibility. Lyrinotch uses original artwork rather than Spotify or Apple logos.

The in-app version is available from **About Lyrinotch → Disclaimer**.

<!-- section: features -->

## Highlights

### A lyric surface for every display

- **Notched MacBooks:** the collapsed island shows the current lyric below the camera housing; hover or expand it for more lines and controls.
- **Other displays:** a floating card appears below the menu bar.
- In **Settings → Display & Interaction**, choose the main display, follow the pointer, pin the overlay to a specific screen, or switch back to preferring a notched display.
- Show desktop lyrics independently of the top overlay. Hover over the unlocked window for hints. Drag the window to move it or drag its bottom-right corner to resize it. Lock it from the menu bar to pass clicks through to the app beneath it. Unlock it there to move or resize it again.
- Lyrinotch saves the display UUID and the window’s relative position on that display to help restore desktop lyrics after a change in display arrangement or resolution.
- Optionally hide in full screen, allow click-through behavior, adjust layout, and choose the expanded presentation mode.
- Choose immediate hover, hover after a short dwell, or click to expand. The default waits 200 ms before expanding and 350 ms after the pointer leaves before collapsing; returning to the overlay cancels the pending collapse.

### Playback that stays out of the way

- Reads title, artist, album, duration, position, artwork, and playback state through local AppleScript Automation.
- Supports Automatic, Prefer Spotify, and Prefer Apple Music selection, with fallback when the preferred player is not playing.
- Keeps previous, play/pause, next, and seek/progress in the main playback area. Show or hide a separate timing-adjustment row for the current track; the app remembers that choice.
- In **Settings → General**, record global hotkeys, disable them individually, or restore defaults. The two hotkeys for showing or hiding desktop lyrics and locking or unlocking the window are off by default. The original four shortcuts are unchanged. Duplicate shortcuts and system registration failures are shown per action.
- Packaged apps also support launch at login.

### Appearance and accessibility

- In Settings, press **⌘F** to find an option. Restoring one tab’s defaults preserves manually selected lyrics, track corrections, and Tap Sync projects.
- **Appearance** previews the notch island, floating card, and desktop lyrics. Preview translations are examples only.
- In **Settings → Appearance**, choose Classic, Dusk, Ocean, or Forest as the default theme for all three views. To use a different theme on one display, select that display, enable its custom theme, and choose a swatch. Turn off the override to follow the default again.
- The island and card share font size and background intensity and can use a color from the album cover. When expanded, they balance the main lyric across lines to avoid leaving a single character on the last line. A lyric can shrink by up to 5% if that saves a line. Your font size setting stays the same.
- Desktop lyrics have their own font, size (17–36 pt), text color, shadow strength, and background opacity. Set background opacity to 0% to show just the text.
- Configure Liquid Glass independently for the notch island and floating card where the running macOS version supports it.
- Uses the chosen interface language across Settings and presentation text.
- Keeps paused controls available so playback can be resumed from the overlay.

<!-- section: lyrics -->

The lyric search window shows the version in use. Lyrinotch recommends synchronized lyrics when the title and artist match and the duration differs by no more than 5 seconds. Recommendations use the loaded results without additional provider requests.

Select a search result to preview its lyrics, timestamps, source, and duration difference before choosing **Apply Lyrics**. Previewing does not replace the current lyrics or make an additional provider request.

For synchronized results, turn on **Follow Playback** to scroll the preview to the current line. This option is off by default. It uses the player’s position without lyric timing corrections and leaves playback and the active lyrics unchanged.

Filter results to synchronized lyrics or a specific source, then keep provider order or sort by the closest duration to the current track. Filtering and sorting use the results already loaded and make no additional provider requests. Empty searches and filters with no matches have distinct guidance.

Before you switch lyric versions or import an LRC file, Lyrinotch saves the previous lyrics locally, including Tap Sync anchors and undo history. It keeps one previous version per track, with separate entries for each player and a limit of 100 tracks in total. Restore and pin the previous version from the search window. Restoring lyrics does not bring back the old per-track timing offset.

## Lyrics, translation, and timing

### Lyric sources

| Source | Network? | Notes |
|--------|----------|-------|
| LRCLIB | Yes | Default provider preference for new installs. |
| NetEase / lyrics.ovh | Yes | Used only when the selected provider preference enables them. |
| Music.app embedded lyrics | Local | Queried when the configured pipeline allows the local Music source. |
| Local `.lrc` import | Local | Explicit file selection; UTF-8 and BOM-marked UTF-16; maximum 1 MB. |
| Tap Sync | Local | Record lyric-line anchors while the track plays and resume the project later. |

Provider preferences control both automatic lookup and manual search. Lyrinotch does not scrape Spotify Web or Apple Music Web, and it does not bundle copyrighted `.lrc` files in this repository.

### Word-by-word highlighting

Turn word-by-word highlighting on or off in **Settings → Appearance**. This effect requires Enhanced LRC lyrics with inline `<mm:ss.xx>` timestamps. Standard line-timed LRC and plain text keep their usual display.

```text
[00:12.00]<00:12.00>Moonlight <00:12.50>fills <00:13.00>the <00:13.50>harbor
```

### Recovery when synchronized lyrics are missing

- Plain lyrics, too few timed lines, and a sparse playback window are reported as different states rather than one generic calibration failure.
- When the current track has no lyrics or a lookup fails, use the offered search, retry, or LRC import actions. Plain lyrics provide a direct route to Tap Sync; unavailable actions stay hidden while playback is not ready or lyrics are loading.
- Import a matching LRC file from Settings or the overlay. If the track or player changes while you select or load the file, Lyrinotch skips the import.
- Use **Tap Sync** to mark lines during one playback. Exact taps remain exact; gaps, intros, and outros are estimated from neighboring anchors and the original cadence.
- Tap Sync drafts, undo history, source fingerprints, and generated timelines can survive restart without retaining the imported file path.

### Translation

Optional translation through MyMemory supports Traditional Chinese, Simplified Chinese, English, and Japanese. Lyrinotch estimates the source language locally and may send the current and next lyric lines to MyMemory with that language and your chosen target language. When both the top overlay and desktop lyrics are hidden, Lyrinotch pauses translation and prefetching.

Under **Settings → Lyrics**, enable **Show translation** and then **Allow translation of local lyrics** to send lines from imported LRC files, Tap Sync, Music app lyrics or unknown sources to MyMemory. This extra permission defaults to off and resets when you turn off translation.

### Timing correction

- Set a global lyric offset for the current setup.
- Adjust the current track in ±0.5-second steps, align the next line immediately, or clear that track’s correction.
- Optional microphone calibration is **off by default** and intended for speaker playback. It compares lyric timestamps with a locally reduced onset/energy envelope.
- Calibration requires usable synchronized lyric points and stable playback. Ambiguous, boundary, interrupted, route-changed, or stale samples are rejected rather than saved.
- Corrections are isolated by player, track identity, lyric timeline, and audio environment.

<!-- section: permissions -->

## Permissions and troubleshooting

### Automation

Lyrinotch needs Automation access for each player it reads or controls.

1. Open Apple Music and/or Spotify first.
2. Open **Lyrinotch Settings → Players**.
3. Select **Authorize** or **Check Permission** next to a player, or use **Check All Permissions** to check both in sequence.
4. Respond to the macOS consent prompt if one appears.

The app distinguishes **Authorized**, **Not authorized**, **Denied**, **Player not open**, **Verification timed out**, and **Not verified**. “Player not open” is not a denied permission—launch that player and check again. If access was denied, enable Lyrinotch under **System Settings → Privacy & Security → Automation** and recheck it in the app.

Changing the app’s signature or running a differently packaged copy can cause macOS to treat it as a different Automation client. Prefer one installed, consistently signed app during regular use.

### Microphone

Microphone permission is requested only after you enable automatic lyric calibration or start a manual recalibration that can use speaker feedback. You can leave it disabled and use LRC import, Tap Sync, or manual offsets instead.

Recording requires recognized speaker output and an identifiable microphone. Pausing playback ends the current calibration and cancels pending retries. If automatic calibration is enabled, resuming playback may start a new calibration. Changing the microphone or output device or denying microphone access also stops calibration.

<!-- section: privacy -->

## Privacy and data flow

Lyrinotch can use fully local lyric sources, but online provider lookup, translation, remote artwork, and update checking require network access.

| Activity | Local / network | What may leave your Mac |
|----------|-----------------|-------------------------|
| Read now-playing; play, pause, skip, or seek | Local Automation | Nothing; Apple events go only to player apps on this Mac. |
| Fetch or search lyrics | Network for enabled providers; optional local Music.app query | Title, artist, duration, album, and related query metadata needed to identify the track. |
| Translate lyrics | Network, optional MyMemory feature | Current and next lyric lines, the inferred source language, and the user-selected target language. |
| Load album artwork | Local and/or network | A remote image request when the player supplies an HTTPS artwork URL. |
| Calibrate timing with a microphone | Local, optional | No microphone audio is uploaded. A 10–18 second pass is reduced in memory to an onset/energy envelope; raw samples are not written to disk. |
| Import LRC or use Tap Sync | Local | Nothing. Parsed timelines, anchors, undo history, track identity, and lyric fingerprints may be stored locally. The original file path is not retained. |
| Check for updates | Network, GitHub | App version and standard HTTP request metadata. |
| Report a problem | GitHub or mail app | Opens a blank template. You can copy, review and paste diagnostics yourself. |
| Spotify / Apple account login | Not used | Lyrinotch stores no Spotify or Apple OAuth tokens. |
| Analytics, ads, or first-party telemetry | None | Lyrinotch operates no user-tracking backend. |

Lyrinotch stores preferences, selected lyrics, track corrections (including calibration confidence and environment fingerprints), and Tap Sync projects locally. It also caches lyrics, artwork, and translations.

Lyrics, artwork and translation requests use in-memory service caches with HTTP caching, cookies and credential storage disabled. Clearing caches or all data also removes the app’s legacy HTTP cache. Normal quit waits for queued local lyric saves and deletions.

Under **Settings → General → Local Data**, choose what to clear. The four options are caches only, corrections for all tracks, manually selected lyrics and Tap Sync projects (including drafts and undo history), or all three groups. Clearing manually selected lyrics or all data also removes saved previous versions. Clearing data preserves your preferences.

Clearing caches cancels pending translations and next-line prefetch while keeping the translation on screen. Hidden lyric windows discard their display content. Deleting only manual lyrics keeps both original lines and translations in the translation cache. Choose **All local lyrics data** to clear both.

For the security-reporting policy and the detailed local-processing commitments, see [SECURITY.md](SECURITY.md).

<!-- section: install -->

## Install a packaged build

When a suitable artifact is available on [GitHub Releases](https://github.com/barrygg11/lyrinotch/releases):

1. Read its release notes and signing/notarization status.
2. Open the DMG.
3. Drag **Lyrinotch.app** to **Applications**, replacing an older copy if needed.
4. Launch the installed app. An unnotarized local build may require **right-click → Open** on first launch.
5. Open the players you use and verify Automation permission in **Settings → Players**.

Launch at login works reliably from a packaged `.app`; it is not intended for `swift run` sessions.

### Requirements

- macOS 14+
- Spotify and/or Music (Apple Music) desktop app
- Automation permission for each player you use
- Optional microphone permission for speaker-based timing calibration
- Xcode 16+ or a Swift 5.10+ toolchain when building from source

<!-- section: build -->

## Build and run from source

```bash
git clone https://github.com/barrygg11/lyrinotch.git
cd lyrinotch

swift build
swift test

# Menu bar app + overlay; keep the terminal session open.
swift run Lyrinotch

# CLI diagnostics / polling modes.
swift run Lyrinotch --cli
swift run Lyrinotch --once
swift run Lyrinotch --cli --interval-ms 1000
swift run Lyrinotch --help
```

Create a local double-clickable app or disk image:

```bash
./scripts/package-app.sh
open dist/Lyrinotch.app

./scripts/create-dmg.sh --local
```

Generated apps, DMGs, checksums, and Swift build products remain outside Git through `.gitignore`.

<!-- section: signing -->

## Signing and distribution modes

| Mode | Intended use | Important behavior |
|------|--------------|--------------------|
| Ad-hoc, default | Local source builds | Not notarized; manual update installation; macOS may ask for permissions again when identity changes. |
| Apple Development | Stable testing on authorized development Macs | Identified local build, but not a public distribution or notarized release. |
| Developer ID Application | Public distribution | Must follow the clean tag, hardened runtime, timestamp, notarization, stapling, integrity, and checksum process. |

Example local Apple Development build—use values from your own Keychain and developer account:

```bash
security find-identity -v -p codesigning

export SIGN_IDENTITY="Apple Development: Your Name (CERTIFICATE_ID)"
export UPDATE_TEAM_ID="YOURTEAMID"
export DMG_SIGN_IDENTITY="$SIGN_IDENTITY"
./scripts/create-dmg.sh --local
```

Do not publish the resulting local DMG as an official release. Maintainers preparing a Developer ID artifact must follow [docs/releasing.md](docs/releasing.md), which covers version/tag checks, code signing, notarization, stapling, mounted-DMG validation, SHA-256 generation, and release verification.

The in-app updater offers automatic replacement only when the running app embeds a trusted Team ID. Before replacing anything, it validates the repository release URL, optional GitHub SHA-256 digest, bundle identifier, version, code signature, and Team ID, then stages the replacement with rollback support.

<!-- section: layout -->

## Project layout and configuration

```text
lyrinotch/
├── README.md                    # English canonical documentation
├── README.zh-Hant.md            # Traditional Chinese
├── README.zh-Hans.md            # Simplified Chinese
├── README.ja.md                 # Japanese
├── Package.swift
├── Resources/                   # Info.plist, entitlements, localized permission text, icons
├── scripts/
│   ├── package-app.sh           # Build dist/Lyrinotch.app
│   ├── create-dmg.sh            # Build and validate a versioned DMG
│   ├── check-readme-sync.sh     # Validate multilingual README parity
│   ├── test-release-notes-checker.sh # Test the release-note validator
│   ├── check-release-notes.sh   # Validate release notes against Info.plist
│   └── check-coverage.sh        # Enforce the CI coverage floor
├── Sources/
│   ├── Lyrinotch/               # App shell, Settings, overlay controller, CLI
│   └── LyrinotchCore/           # Models, services, localization, shared UI
├── Tests/LyrinotchTests/
└── docs/                        # Release notes, roadmap, and release process
```

Public project, support, and update metadata is configured in `Sources/Lyrinotch/App/AppInfo.swift`:

| Field | Purpose |
|-------|---------|
| `repositoryURL` | Issues and update release origin |
| `koFiURL` and other support URLs | Support-window destinations |
| `supportEmail` | Security/support mail fallback |

<!-- section: verification -->

The overlay schedules collapsed lyric changes and interlude countdowns as needed, keeps expanded progress at 20 Hz, and stops its display timer while paused or hidden. Local diagnostics include cumulative process CPU time, display timer firings, and overlay publications; see [performance measurement](docs/performance.md).

## Verification

CI verifies multilingual documentation and release notes, strict Swift concurrency, an optimized Release build, tests with code coverage, and a 25% production-source line coverage floor.

```bash
bash scripts/check-readme-sync.sh
bash scripts/test-release-notes-checker.sh
bash scripts/check-release-notes.sh

swift test --enable-code-coverage \
  -Xswiftc -strict-concurrency=complete \
  -Xswiftc -warn-concurrency \
  -Xswiftc -warnings-as-errors

bash scripts/check-coverage.sh 25
swift build -c release
```

The README checker requires identical revision/version markers and section order across all four languages, and rejects missing local Markdown link targets.

<!-- section: contributing -->

## Contributing and support

Focused pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md), keep provider/privacy behavior explicit, update all four READMEs when public behavior changes, and run the verification commands above.

- General bugs and feature requests: [GitHub Issues](https://github.com/barrygg11/lyrinotch/issues)
- Copy diagnostics under **About → Copy diagnostics**.
- Security-sensitive reports: [SECURITY.md](SECURITY.md)
- Project support: [Ko-fi](https://ko-fi.com/barrylai)

Quick repository commitments:

- Original app and menu-bar artwork; no Spotify or Apple official logos.
- No copyrighted lyric database or lyric files committed to the repository.
- No first-party analytics, ad SDK, or tracking backend.
- Automation and microphone permissions are explained and optional features remain optional.

<!-- section: license -->

## License

[MIT](LICENSE) — Copyright © 2026 barry.

Third-party names, trademarks, lyrics, music, and artwork remain the property of their respective owners and are used only to identify compatibility or display user-requested media.
