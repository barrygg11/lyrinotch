# Lyrinotch 1.1.0

> Build 3 · macOS 14+

This update makes overlay controls easier to use, adds lyric-search filters and recovery actions, and lets you customize each global hotkey.

## Highlights

- Keep playback controls in the main overlay row and show or hide a separate timing-adjustment row. Your choice is saved.
- Choose immediate hover, a short dwell, or click to expand. The default waits 200 ms before expanding and 350 ms after the pointer leaves before collapsing.
- Record custom hotkeys for the four existing actions, disable individual actions, or restore defaults. Duplicate shortcuts and system registration failures have clear feedback.

## Improved

- Filter lyric searches to synchronized lyrics or a specific source, and choose provider order or the closest duration to the current track. Filtering and sorting use already-loaded results without additional provider requests.
- Distinguish an empty search from filters that hide all results, with actions to continue searching or adjust filters.
- When lyrics are missing or a lookup fails, use the available search, retry, and LRC import actions. Plain lyrics offer a direct route to Tap Sync.
- Returning to the overlay cancels a pending collapse. Clicking expands immediately, and clicking outside collapses immediately unless the overlay is set to stay expanded.
- Hotkey recording rejects unsupported combinations and duplicate bindings; Escape cancels recording, and existing global actions are suspended while recording.
- Resize the overlay when translated lyrics arrive or disappear, keeping its top edge in place and the timing controls visible.
- Releasing a drag outside the overlay starts the normal collapse delay without requiring another pointer movement.
- Package both standard macOS and legacy flat SwiftPM resource bundles without adding conflicting metadata.
- Require an Apple Developer ID signature matching the expected app and Team ID before an automatic update, and validate the final incoming copy again before replacement.
- Limit update metadata and subprocess output, and restrict release links to this project's GitHub repository.
- Read temporary artwork through verified file descriptors and reject symbolic links, non-regular files, oversized images, and multi-frame images.

## Install or update

1. When a release artifact is available, check its signing and notarization status, then open **Lyrinotch-1.1.0.dmg**.
2. Quit the previous Lyrinotch instance, then drag **Lyrinotch** to **Applications** and replace the previous copy.
3. Open Lyrinotch and review your overlay interaction mode, timing-adjustment visibility, and global hotkeys in Settings.

## After updating

- Existing preferences and the four default hotkey combinations are retained. Shortcuts can now be configured individually.
- The new default hover behavior uses a short dwell before expanding. Choose immediate hover or click in Settings if you prefer another behavior.

## Known issues

- Source-built ad-hoc artifacts are local testing builds and are not notarized public releases.
- Other apps or macOS may reserve a shortcut. If an action reports a registration failure, choose another combination.
