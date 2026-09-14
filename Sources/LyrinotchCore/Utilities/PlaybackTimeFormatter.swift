import Foundation

/// Formats playback values only after validating external or mutable track data.
public enum PlaybackTimeFormatter {
    public static func minutesSeconds(_ seconds: TimeInterval?) -> String {
        guard let seconds = LyricsInputLimits.validDuration(seconds),
              let total = Int(exactly: seconds.rounded(.down))
        else { return "--:--" }
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    public static func minutesSecondsAndTenths(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite,
              let clamped = LyricsInputLimits.validDuration(max(0, seconds)),
              let total = Int(exactly: clamped.rounded(.down))
        else { return "--:--.-" }
        let minutes = total / 60
        let remainder = clamped - Double(minutes * 60)
        return "\(minutes):" + String(format: "%04.1f", remainder)
    }
}
