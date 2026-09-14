# Lyrinotch 1.0.2

> Build 2 · macOS 14+

This update adds lyric search previews, reduces unnecessary overlay work, and strengthens lyric calibration privacy and player metadata handling.

## Highlights

- Preview a search result's lyrics, timing, source, and duration difference before applying it.

## Improved

- The collapsed overlay updates at lyric boundaries and countdown changes, while paused and hidden overlays stop their display timer.
- Equalizer animation uses Core Animation and pauses when hidden, reducing repeated SwiftUI work.
- Local diagnostics include process CPU time and overlay update counters for performance comparisons.

## Fixed

- Applying searched lyrics now respects the automatic calibration setting; explicit manual recalibration remains available.
- Long titles with unmatched brackets no longer cause excessive processing during lyric searches.
- Spotify and Apple Music metadata is checked before parsing, and invalid playback times are handled safely in the overlay and Tap Sync.

## Install or update

1. Open **Lyrinotch-1.0.2.dmg**.
2. Quit the previous Lyrinotch instance, then drag **Lyrinotch** to **Applications** and replace the previous copy.
3. Open Lyrinotch and confirm your preferred player and calibration settings.

## Known issues

- Source-built ad-hoc artifacts are local testing builds and are not notarized public releases.
- Custom legacy player serializers must reject the field separator in metadata; the built-in Spotify and Apple Music scripts already enforce this restriction.
