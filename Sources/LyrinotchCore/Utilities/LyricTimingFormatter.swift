import Foundation

/// Describes the visible effect of a playhead offset: positive means earlier lyrics.
public enum LyricTimingFormatter {
    public static func description(seconds: Double) -> String {
        guard abs(seconds) >= 0.05 else { return L10n.t("timing.unchanged") }
        return L10n.t(seconds > 0 ? "timing.earlier" : "timing.later", abs(seconds))
    }
}
