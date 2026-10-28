# Lyrinotch 1.1.1

> Build 4 · macOS 14+

This update hardens update verification and limits external input while retaining the overlay and hotkey improvements from 1.1.0.

## Improved

- Require an Apple Developer ID signature matching the expected app and Team ID before an automatic update, and validate the final incoming copy again before replacement.
- Limit update metadata and subprocess output, and restrict release links to this project's GitHub repository.
- Read temporary artwork through verified file descriptors and reject symbolic links, non-regular files, oversized images, and multi-frame images.

## Install or update

1. For this local Apple Development build, open **Lyrinotch-1.1.1.dmg** on the authorized development Mac.
2. Quit Lyrinotch, then drag **Lyrinotch** to **Applications** and replace the previous copy.
3. Open Lyrinotch. Existing preferences are retained.

## After updating

- This local build uses manual installation for updates.
- Animated or multi-frame artwork is skipped; playback and lyrics remain available.

## Known issues

- This Apple Development build is not notarized and is intended for authorized development Macs.
- Developer ID-signed release artifacts and end-to-end automatic update validation remain pending.
