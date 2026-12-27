import AppKit
import CoreText
import SwiftUI
import XCTest
import Vision
@testable import LyrinotchCore

final class OverlayExpandedLayoutTests: XCTestCase {
    private let longLyric = "這是一段需要換行顯示的長歌詞，確認大字體顯示時仍有足夠空間容納兩行文字"

    func testBalancedLyricsKeepTheOriginalSizeUnlessReducingItSavesARow() {
        let layout = ExpandedLyricLayout()
        let size: CGFloat = 24.0 * 1.08
        let notch = layout.metrics(for: longLyric, fontSize: size, width: 424, lineLimit: 3)
        XCTAssertGreaterThanOrEqual(notch.fontSize, size * 0.95)
        XCTAssertLessThanOrEqual(notch.fontSize, size)
        XCTAssertLessThanOrEqual(notch.width, 424)
        assertBalanced(longLyric, metrics: notch, expectedRows: 2)

        let floating = layout.metrics(for: longLyric, fontSize: size, width: 508, lineLimit: 2)
        XCTAssertEqual(floating.fontSize, size)
        assertBalanced(longLyric, metrics: floating, expectedRows: 2)

        let threeRows = String(repeating: "風", count: 38)
        let fullSize = layout.metrics(for: threeRows, fontSize: size, width: 424, lineLimit: 3)
        XCTAssertEqual(fullSize.fontSize, size)
        assertBalanced(threeRows, metrics: fullSize, expectedRows: 3)

        for text in ["短歌詞", "保留\n原始換行", String(repeating: "字", count: 500)] {
            XCTAssertEqual(layout.metrics(for: text, fontSize: size, width: 424, lineLimit: 3),
                           .init(fontSize: size, width: 424))
        }
    }

    private func assertBalanced(_ text: String, metrics: ExpandedLyricLayout.Metrics, expectedRows: Int,
                                file: StaticString = #filePath, line: UInt = #line) {
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: metrics.fontSize, weight: .semibold)
        ])
        let setter = CTTypesetterCreateWithAttributedString(label)
        var lengths: [Int] = []
        var offset = 0
        while offset < label.length {
            let count = CTTypesetterSuggestLineBreak(setter, offset, metrics.width)
            guard count > 0 else { return XCTFail("No fitting characters", file: file, line: line) }
            lengths.append(count)
            offset += count
        }
        XCTAssertEqual(lengths.count, expectedRows, file: file, line: line)
        XCTAssertLessThanOrEqual((lengths.max() ?? 0) - (lengths.min() ?? 0), 2,
                                 "Unbalanced CJK rows: \(lengths)", file: file, line: line)
    }

    @MainActor
    func testTimingControlsRemainVisibleBelowLargeBilingualLyrics() async throws {
        for style in [OverlayPresentationStyle.notchIsland, .floatingHUD] {
            var appearance = OverlayAppearance(fontSize: 24, showTrackTitle: true, showAdjacentLines: true)
            appearance.showTimingControls = true
            try await assertRenderedLayout(appearance: appearance, style: style, longLyrics: true)
        }
    }

    @MainActor
    func testExpandedInterludeLayout() async throws {
        for style in [OverlayPresentationStyle.notchIsland, .floatingHUD] {
            for font in [12.0, 24.0] {
                for adjacent in [false, true] {
                    try await assertRenderedLayout(
                        appearance: OverlayAppearance(fontSize: font, showAdjacentLines: adjacent),
                        style: style, longLyrics: false
                    )
                }
            }
        }
    }

    @MainActor
    func testLongLyricsAndTranslationStayAboveScrubber() async throws {
        for style in [OverlayPresentationStyle.notchIsland, .floatingHUD] {
            try await assertRenderedLayout(
                appearance: OverlayAppearance(fontSize: 24, showTrackTitle: true, showAdjacentLines: true),
                style: style, longLyrics: true
            )
        }
    }

    func testScrubberDetectionIgnoresBackgroundAndFindsBarUnderOverlappingText() {
        for scale in [1, 2] {
            let top = 20 * scale
            func detect(withBar: Bool) -> Int? {
                scrubberTop(width: 100, height: 60 * scale, scale: CGFloat(scale)) { x, y in
                    // A centered label overlaps the top half of the bar.
                    if (30...70).contains(x), (10 * scale..<22 * scale).contains(y) { return 0.8 }
                    if withBar, (top..<top + 4 * scale).contains(y) { return 0.24 }
                    // A wide timing panel below the bar has similar contrast.
                    if (32 * scale..<48 * scale).contains(y) { return 0.24 }
                    return 0.14
                }
            }
            XCTAssertNil(detect(withBar: false))
            XCTAssertEqual(detect(withBar: true), top)
        }
    }

    private func scrubberTop(width: Int, height: Int, scale: CGFloat,
                             brightness: (Int, Int) -> CGFloat) -> Int? {
        // A progress track spans the middle 70% of the image. Its darkest
        // sample stays bright even if text crosses part of the track.
        let columns = stride(from: 15, through: 85, by: 2).map { width * $0 / 100 }
        let rows = (0..<height).map { y in
            columns.reduce(CGFloat(1)) { min($0, brightness($1, y)) }
        }
        // Look for both edges of the 4 pt track, allowing a pixel for
        // antialiasing. Search independently of OCR so overlaps still fail.
        let thickness = Int((4 * scale).rounded())
        guard thickness > 0, height >= thickness + 4 else { return nil }
        return (2..<(height - thickness - 1)).first { top in
            let background = max(rows[top - 2], rows[top + thickness + 1])
            return rows[top..<(top + thickness)].allSatisfy { $0 - background > 0.03 }
        }
    }

    @MainActor
    private func assertRenderedLayout(appearance: OverlayAppearance, style: OverlayPresentationStyle,
                                      longLyrics: Bool) async throws {
        let oldLanguage = L10n.current
        L10n.current = .traditionalChinese
        defer { L10n.current = oldLanguage }
        let lines = longLyrics ? [
            LyricLine(time: 0, text: "PREVIOUS LINE"),
            LyricLine(time: 5, text: longLyric),
            LyricLine(time: 33, text: "NEXT PREVIEW")
        ] : [LyricLine(time: 33, text: "下一句歌詞排版測試")]
        let translation = longLyrics ? "TRANSLATION needs enough room for two lines of translated text." : nil
        let view = NotchOverlayView(
            track: Track(id: "layout", name: "測試歌曲", artist: "歌手", album: nil,
                         duration: 206, position: 9, isPlaying: true),
            lines: lines, position: 9,
            appearance: appearance, islandMode: .expanded,
            presentationStyle: style,
            playerSource: .spotify, translationText: translation, isPresentationActive: false
        )
        let host = NSHostingView(rootView: view)
        let size = IslandVisualGeometry.contentSize(
            presentation: style, deviceNotch: CGSize(width: 180, height: 32), islandExtraWidth: 0,
            showAdjacentLines: appearance.showAdjacentLines, hasTranslation: longLyrics,
            fontSize: appearance.fontSize,
            showTimingControls: appearance.showTimingControls
        )
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        host.setFrameSize(size)
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: "/private/tmp/lyrinotch-layout-\(style.rawValue)-\(Int(appearance.fontSize))-\(appearance.showAdjacentLines)-\(longLyrics)-timing-\(appearance.showTimingControls).png"))

        // Check the rendered pixels, not a copy of the layout's height formula.
        // OCR locates the preview text; a continuous horizontal run locates the seek bar.
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: XCTUnwrap(rep.cgImage)).perform([request])
        let preview = try XCTUnwrap(request.results?.first {
            $0.topCandidates(1).first?.string.contains(longLyrics ? "NEXT PREVIEW" : "下一句") == true
        })
        let bottom = (1 - preview.boundingBox.minY) * Double(rep.pixelsHigh)
        let scale = CGFloat(rep.pixelsHigh) / size.height
        let barTop = try XCTUnwrap(scrubberTop(width: rep.pixelsWide, height: rep.pixelsHigh, scale: scale) { x, y in
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return 0 }
            return (color.redComponent + color.greenComponent + color.blueComponent) / 3
        }, "Could not locate the rendered progress track")
        XCTAssertLessThan(bottom + 8, Double(barTop), "Preview text must end above the progress bar: \(style), font \(appearance.fontSize)")
        if longLyrics {
            let translated = try XCTUnwrap(request.results?.first {
                $0.topCandidates(1).first?.string.contains("TRANSLATION") == true
            })
            XCTAssertGreaterThan(translated.boundingBox.minY, preview.boundingBox.maxY,
                                 "Translation and next lyric must occupy separate rows")
            // A single orphaned 字 can go undetected by OCR. Check for ink
            // outside the center third on the row directly above the translation.
            let top = Int((1 - translated.boundingBox.maxY) * CGFloat(rep.pixelsHigh))
            let lastRow = max(0, top - Int(29 * scale))..<max(0, top - Int(7 * scale))
            let hasWideLastRow = lastRow.contains { y in
                (rep.pixelsWide / 4 ..< rep.pixelsWide / 3).contains { x in
                    let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    return (color?.redComponent ?? 0) > 0.85
                }
            }
            XCTAssertTrue(hasWideLastRow, "The last primary lyric row must not contain a lone character")
        }
        if appearance.showTimingControls {
            let timing = try XCTUnwrap(request.results?.first {
                $0.topCandidates(1).first?.string.contains("0.5") == true
            }, "Timing adjustment buttons must be visible, not clipped")
            XCTAssertLessThan(timing.boundingBox.maxY, preview.boundingBox.minY,
                              "Timing controls must be below the lyrics")
        }
    }
}
