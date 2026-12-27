import AppKit
import CoreText

/// Balance a single SwiftUI Text by constraining its wrapping width. Inserting
/// newlines into the lyric would invalidate Enhanced LRC character offsets.
final class ExpandedLyricLayout {
    struct Metrics: Equatable {
        let fontSize: CGFloat
        let width: CGFloat
    }

    private struct Request: Equatable {
        let text: String
        let fontSize: CGFloat
        let width: CGFloat
        let lineLimit: Int
    }

    // One entry per overlay. Neither playback ticks nor changes to the sung
    // prefix require shaping the text again.
    private var last: (request: Request, metrics: Metrics)?

    func metrics(for text: String, fontSize: CGFloat, width: CGFloat, lineLimit: Int) -> Metrics {
        let request = Request(text: text, fontSize: fontSize, width: width, lineLimit: lineLimit)
        if let last, last.request == request { return last.metrics }
        let result = Self.measure(request)
        last = (request, result)
        return result
    }

    private static func measure(_ request: Request) -> Metrics {
        let original = Metrics(fontSize: request.fontSize, width: request.width)
        // Leave unusually large or explicitly formatted input to native truncation.
        guard !request.text.isEmpty, request.text.utf8.count <= 1_024,
              !request.text.contains(where: \.isNewline), request.lineLimit > 0,
              request.width > 0, request.width.isFinite else { return original }

        let length = request.text.utf16.count
        func typesetter(at size: CGFloat) -> CTTypesetter {
            let attributed = NSAttributedString(
                string: request.text,
                attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]
            )
            return CTTypesetterCreateWithAttributedString(attributed)
        }
        func rows(_ typesetter: CTTypesetter, width: CGFloat) -> Int {
            var offset = 0
            for row in 1...request.lineLimit {
                offset += CTTypesetterSuggestLineBreak(typesetter, offset, width)
                if offset >= length { return row }
            }
            return request.lineLimit + 1
        }

        var size = request.fontSize
        var setter = typesetter(at: size)
        var count = rows(setter, width: request.width)
        guard count > 1 else { return original }

        // Only reduce the font if it actually saves a row. The surrounding
        // lyric slot always retains the user's original height budget.
        let smaller = typesetter(at: size * 0.95)
        let smallerCount = rows(smaller, width: request.width)
        if smallerCount < count {
            size *= 0.95
            setter = smaller
            count = smallerCount
        }
        guard count <= request.lineLimit else { return original }
        guard count > 1 else { return Metrics(fontSize: size, width: request.width) }

        // Find the narrowest width that keeps all rows, letting Core Text
        // choose legal word, punctuation and grapheme boundaries.
        var lower: CGFloat = 0
        var upper = request.width
        while upper - lower > 1 {
            let middle = (upper + lower) / 2
            if rows(setter, width: middle) <= count {
                upper = middle
            } else {
                lower = middle
            }
        }
        return Metrics(fontSize: size, width: min(request.width, ceil(upper) + 1))
    }
}
