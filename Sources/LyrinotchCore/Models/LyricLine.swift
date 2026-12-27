import Foundation

/// The start of a sung span, measured in track seconds and Swift Characters.
/// Offsets are grapheme counts, not byte or UTF-16 indices.
public struct LyricWordTiming: Codable, Equatable, Sendable {
    public let time: TimeInterval
    public let characterOffset: Int

    public init(time: TimeInterval, characterOffset: Int) {
        self.time = time
        self.characterOffset = characterOffset
    }
}

/// One timed lyric line (LRC-style).
public struct LyricLine: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(time)-\(text)" }
    /// Start time in seconds from track start.
    public var time: TimeInterval {
        didSet { if time != oldValue { wordTimings = [] } }
    }
    public var text: String {
        didSet { if text != oldValue { wordTimings = [] } }
    }
    public private(set) var wordTimings: [LyricWordTiming]
    public var hasWordTiming: Bool { !wordTimings.isEmpty }

    public init(time: TimeInterval, text: String, wordTimings: [LyricWordTiming] = []) {
        self.time = time
        self.text = text
        self.wordTimings = []
        guard let first = wordTimings.first, first.characterOffset == 0,
              wordTimings.count <= LyricsInputLimits.maximumWordTimingsPerLine,
              let last = wordTimings.last, last.characterOffset < text.count
        else { return }
        var previousTime = time
        var previousOffset = -1
        for word in wordTimings {
            guard LyricsInputLimits.validTimestamp(word.time) != nil,
                  word.time >= previousTime, word.characterOffset > previousOffset
            else { return }
            previousTime = word.time
            previousOffset = word.characterOffset
        }
        self.wordTimings = wordTimings
    }

    private enum CodingKeys: CodingKey {
        case time, text, wordTimings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A legacy or damaged word table must not invalidate a pinned song.
        var words: [LyricWordTiming] = []
        if var table = try? c.nestedUnkeyedContainer(forKey: .wordTimings),
           let count = table.count, count <= LyricsInputLimits.maximumWordTimingsPerLine {
            while !table.isAtEnd {
                guard let word = try? table.decode(LyricWordTiming.self) else {
                    words = []
                    break
                }
                words.append(word)
            }
        }
        self.init(time: try c.decode(TimeInterval.self, forKey: .time),
                  text: try c.decode(String.self, forKey: .text), wordTimings: words)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(time, forKey: .time)
        try c.encode(text, forKey: .text)
        if hasWordTiming { try c.encode(wordTimings, forKey: .wordTimings) }
    }

    /// Include the current word and any spaces up to the next marker.
    public func highlightedPrefix(at position: TimeInterval) -> String {
        guard position.isFinite, hasWordTiming else { return "" }
        let next = nextWordIndex(after: position)
        guard next > 0 else { return "" }
        if next == wordTimings.endIndex { return text }
        return String(text.prefix(wordTimings[next].characterOffset))
    }

    public func nextWordTime(after position: TimeInterval) -> TimeInterval? {
        guard position.isFinite, hasWordTiming else { return nil }
        let next = nextWordIndex(after: position)
        return next < wordTimings.endIndex ? wordTimings[next].time : nil
    }

    /// Upper bound so simultaneous words advance together, including at time zero.
    private func nextWordIndex(after position: TimeInterval) -> Int {
        var lower = 0, upper = wordTimings.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if wordTimings[middle].time <= position { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }

    public var timeString: String {
        guard time.isFinite, time >= 0, time < Double(Int.max - 1) else {
            return "--:--"
        }
        let total = Int(time.rounded(.down))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    /// Upper bound in a sorted timeline, or endIndex when there is no later line.
    /// A seek or word change near the end of a long track needn't scan the entire song.
    package static func upperBound(in lines: [LyricLine], at position: TimeInterval) -> Int {
        var lower = lines.startIndex, upper = lines.endIndex
        while lower < upper {
            let middle = (lower + upper) / 2
            if lines[middle].time <= position { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }

    /// The last line wins when several lines share the same timestamp.
    public static func activeIndex(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        let next = upperBound(in: lines, at: position)
        return next == lines.startIndex ? nil : next - 1
    }

    /// First non-empty timed line strictly after the current lyric playhead.
    public static func nextNonEmpty(
        in lines: [LyricLine],
        after position: TimeInterval
    ) -> LyricLine? {
        lines[upperBound(in: lines, at: position)...].first { line in
            line.time > position
                && !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Whole seconds remaining until this line, rounded up for a stable countdown.
    public func secondsUntil(startingAt position: TimeInterval) -> Int {
        guard time.isFinite, position.isFinite else { return 0 }
        let remaining = time - position
        guard remaining.isFinite,
              remaining >= Double(Int.min + 1),
              remaining < Double(Int.max - 1)
        else { return 0 }
        return max(0, Int(ceil(remaining)))
    }
}
