import Foundation
import LyrinotchCore

/// Memoizes timeline estimation and Chinese conversion used by the 10 Hz overlay path.
struct LyricsDisplayCache {
    private var rawDuration: TimeInterval?
    private var rawLines: [LyricLine] = []
    private var hasRawValue = false
    private var displayDuration: TimeInterval?
    private var displayTraditional = false
    private var displayLines: [LyricLine] = []
    private var hasDisplayValue = false

    mutating func invalidate() {
        self = Self()
    }

    mutating func raw(snapshot: LyricsSnapshot, duration: TimeInterval?) -> [LyricLine] {
        if hasRawValue, rawDuration == duration { return rawLines }
        rawLines = snapshot.displayLines(duration: duration)
        rawDuration = duration
        hasRawValue = true
        hasDisplayValue = false
        return rawLines
    }

    mutating func display(
        snapshot: LyricsSnapshot,
        duration: TimeInterval?,
        traditional: Bool
    ) -> [LyricLine] {
        if hasDisplayValue,
           displayDuration == duration,
           displayTraditional == traditional
        {
            return displayLines
        }
        let source = raw(snapshot: snapshot, duration: duration)
        displayLines = traditional
            ? source.map { Self.convertedLine($0, using: TrackQueryNormalizer.traditionalChinese) }
            : source
        displayDuration = duration
        displayTraditional = traditional
        hasDisplayValue = true
        return displayLines
    }

    static func convertedLine(_ line: LyricLine, using convert: (String) -> String) -> LyricLine {
        // Convert the whole phrase first so ICU can disambiguate neighboring characters.
        let converted = convert(line.text)
        if converted == line.text { return line }
        guard line.hasWordTiming, converted.count != line.text.count else {
            return LyricLine(time: line.time, text: converted, wordTimings: line.wordTimings)
        }

        // A length-changing conversion needs offsets in the converted string.
        var text = ""
        var words: [LyricWordTiming] = []
        var start = line.text.startIndex, characterCount = 0
        for (index, word) in line.wordTimings.enumerated() {
            let end: String.Index
            if index + 1 < line.wordTimings.count {
                let length = line.wordTimings[index + 1].characterOffset - word.characterOffset
                end = line.text.index(start, offsetBy: length)
            } else {
                end = line.text.endIndex
            }
            let span = convert(String(line.text[start..<end]))
            words.append(LyricWordTiming(time: word.time, characterOffset: characterCount))
            characterCount += span.count
            text.append(span)
            start = end
        }
        return LyricLine(time: line.time, text: text, wordTimings: words)
    }
}
