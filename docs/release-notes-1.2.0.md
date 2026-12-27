# Lyrinotch 1.2.0

> Build 6 · macOS 14+

Lyrinotch saves edits one song at a time, reuses recent lyrics when you skip back, and checks idle players less often.

## Improved

- Tap Sync saves only the edited song. Consecutive pending edits to the same song share a write, and quitting waits for the last accepted change.
- Going back to a recent song can reuse its lyrics, even after switching between Spotify and Apple Music. Refreshing lyrics only refreshes the current song. Changing the lyrics provider resets automatic results across songs.
- Playback notifications prompt a fresh check. Lyrinotch backs off while paused or idle and skips AppleScript queries for closed players.
- Hidden lyrics windows skip display updates and translation requests.

## Fixed

- Changing the audio route and song together preserves the incoming song's manual timing correction.
- A saved selection evicted from the 100-song collection can no longer reappear from the automatic lyrics cache.

## Install or update

1. Quit Lyrinotch and open **Lyrinotch-1.2.0.dmg**.
2. Drag **Lyrinotch** to **Applications** and replace the previous copy.
3. Open Lyrinotch.

## After updating

- Lyrinotch automatically migrates saved lyric selections on first access. Earlier versions cannot read the new per-song format. Back up your app data before upgrading if you plan to downgrade.
