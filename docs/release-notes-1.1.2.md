# Lyrinotch 1.1.2

> Build 5 · macOS 14+

This update keeps saved lyric timing stable and fixes issues with translation, microphone calibration, and hover controls.

## Fixed

- Reopening a song or restoring its previous lyrics preserves the saved line and word timestamps, even when an imported timeline needed a large adjustment.
- Songs with a player ID or title can load manually selected lyrics when the artist is missing.
- Changing the global lyric offset cancels the current calibration and pending confirmations, clears the progress indicator, and preserves the saved offset for the song.
- Korean lyrics now use Korean as the source language for translation. Both lyrics windows respect the selected translation language independently of the original lyrics' Chinese display setting.
- After you collapse the overlay with a keyboard shortcut while the pointer is outside it, the first hover opens it again.

## Install or update

1. Quit Lyrinotch and open **Lyrinotch-1.1.2.dmg**.
2. Drag **Lyrinotch** to **Applications** and replace the previous copy.
3. Open Lyrinotch.
