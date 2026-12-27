import Foundation

/// Parses LRC timed lyrics into `[LyricLine]`.
public enum LRCParser {
    /// Matches `[mm:ss.xx]` or `[mm:ss.xxx]` or `[mm:ss]` optionally repeated.
    private static let linePattern = try! NSRegularExpression(
        pattern: #"^((?:\[\d{1,2}:\d{2}(?:\.\d{1,3})?\])+)(.*)$"#,
        options: []
    )

    private static let tagPattern = try! NSRegularExpression(
        pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#,
        options: []
    )

    // Recognize malformed time-like tags too, so they can be removed without
    // treating literal angle brackets (e.g. "<3" or "<chorus>") as timing.
    private static let wordPattern = try! NSRegularExpression(
        pattern: #"<(?:([0-9]{1,2}):([0-5][0-9])(?:\.([0-9]{1,3}))?|[+-]?[0-9]+:[^<>]*)>"#
    )

    private static let offsetPattern = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\]"#,
        options: [.caseInsensitive]
    )

    private static func parsedEmbeddedOffsetSeconds(in lrc: String) -> Double? {
        let ns = lrc as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard let match = offsetPattern.firstMatch(in: lrc, options: [], range: full),
              match.numberOfRanges >= 2
        else { return nil }
        guard let ms = Double(ns.substring(with: match.range(at: 1))), ms.isFinite else {
            return nil
        }
        let seconds = ms / 1000.0
        guard seconds.isFinite,
              abs(seconds) <= LyricsInputLimits.maximumEmbeddedOffsetSeconds
        else { return nil }
        return seconds
    }

    /// Embedded `[offset:±ms]` shift (milliseconds added to every timestamp).
    /// Out-of-policy values are reported as zero for compatibility; `parse` rejects
    /// the document rather than silently changing its timeline.
    public static func embeddedOffsetSeconds(in lrc: String) -> Double {
        parsedEmbeddedOffsetSeconds(in: lrc) ?? 0
    }

    /// Keep millisecond arithmetic exact through offsets and repeated choruses.
    private static func milliseconds(_ tag: NSTextCheckingResult, in source: NSString) -> Int? {
        guard tag.range(at: 1).location != NSNotFound,
              let minutes = Int(source.substring(with: tag.range(at: 1))),
              let seconds = Int(source.substring(with: tag.range(at: 2)))
        else { return nil }
        var fraction = 0
        if tag.range(at: 3).location != NSNotFound {
            let digits = source.substring(with: tag.range(at: 3))
            guard let value = Int(digits.padding(toLength: 3, withPad: "0", startingAt: 0)) else { return nil }
            fraction = value
        }
        return (minutes * 60 + seconds) * 1_000 + fraction
    }

    private struct WordStart {
        let relativeMilliseconds: Int
        let characterOffset: Int
    }

    private static func parseWords(_ raw: String, lineStart: Int) -> (text: String, starts: [WordStart]) {
        guard raw.contains("<") else { return (raw, []) }
        let source = raw as NSString
        let tags = wordPattern.matches(in: raw, range: NSRange(location: 0, length: source.length))
        guard !tags.isEmpty else { return (raw, []) }

        var text = ""
        var starts: [WordStart] = []
        var cursor = 0, characterCount = 0
        var currentTime = lineStart
        var valid = true, hasExplicitWord = false
        func appendText(until end: Int) {
            guard end > cursor else { return }
            var piece = source.substring(with: NSRange(location: cursor, length: end - cursor))
            if text.isEmpty { piece = String(piece.drop(while: \.isWhitespace)) }
            if !piece.allSatisfy(\.isWhitespace) {
                // Untagged opening words start at the line timestamp. Ignore
                // consecutive tags and a final marker with no following text.
                if cursor > 0 { hasExplicitWord = true }
                if starts.count >= LyricsInputLimits.maximumWordTimingsPerLine { valid = false }
                if valid {
                    starts.append(WordStart(relativeMilliseconds: currentTime - lineStart,
                                            characterOffset: characterCount))
                }
            }
            text.append(piece)
            characterCount += piece.count
        }
        for tag in tags {
            appendText(until: tag.range.location)
            if let time = milliseconds(tag, in: source), time >= currentTime {
                currentTime = time
            } else {
                valid = false
            }
            cursor = NSMaxRange(tag.range)
        }
        appendText(until: source.length)
        // Removing a marker inside a grapheme can join two partial characters.
        // Keep the intact lyric and fall back to line timing in that case.
        let canHighlight = valid && hasExplicitWord && characterCount == text.count
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), canHighlight ? starts : [])
    }

    public static func parse(
        _ lrc: String,
        maximumLines: Int? = nil
    ) -> [LyricLine] {
        var result: [LyricLine] = []
        let hasOffsetTag = offsetPattern.firstMatch(
            in: lrc,
            options: [],
            range: NSRange(location: 0, length: (lrc as NSString).length)
        ) != nil
        let offset = hasOffsetTag ? parsedEmbeddedOffsetSeconds(in: lrc) : 0
        guard let offset else { return [] }
        let shift = Int((offset * 1_000).rounded())
        var remainingWords = LyricsInputLimits.maximumWordTimingsPerTimeline

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            guard let match = linePattern.firstMatch(in: line, options: [], range: full) else {
                continue
            }

            let tagsPart = ns.substring(with: match.range(at: 1))
            let text = ns.substring(with: match.range(at: 2))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // Skip metadata tags like [ar:], [ti:], [al:] when they don't match time pattern.
            let tagNS = tagsPart as NSString
            let tagFull = NSRange(location: 0, length: tagNS.length)
            let tagMatches = tagPattern.matches(in: tagsPart, options: [], range: tagFull)
            guard let first = tagMatches.first, let anchor = milliseconds(first, in: tagNS) else { continue }
            let parsed = parseWords(text, lineStart: anchor)

            for tag in tagMatches {
                if let maximumLines, result.count >= maximumLines { break }
                guard let lineTime = milliseconds(tag, in: tagNS) else { continue }
                let start = lineTime + shift
                let time = Double(max(0, start)) / 1_000
                guard LyricsInputLimits.validTimestamp(time) != nil else { return [] }
                var words: [LyricWordTiming] = []
                if parsed.starts.count <= remainingWords {
                    remainingWords -= parsed.starts.count
                    words = parsed.starts.map { word in
                        LyricWordTiming(time: Double(max(0, start + word.relativeMilliseconds)) / 1_000,
                                        characterOffset: word.characterOffset)
                    }
                }
                result.append(LyricLine(time: time, text: parsed.text, wordTimings: words))
            }
            if let maximumLines, result.count >= maximumLines { break }
        }

        return result.sorted { $0.time < $1.time }
    }
}
