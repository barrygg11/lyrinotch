import AppKit
import SwiftUI
import XCTest
import Vision
@testable import LyrinotchCore

final class OverlayExpandedLayoutTests: XCTestCase {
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

    @MainActor
    private func assertRenderedLayout(appearance: OverlayAppearance, style: OverlayPresentationStyle,
                                      longLyrics: Bool) async throws {
        let oldLanguage = L10n.current
        L10n.current = .traditionalChinese
        defer { L10n.current = oldLanguage }
        let lines = longLyrics ? [
            LyricLine(time: 0, text: "PREVIOUS LINE"),
            LyricLine(time: 5, text: "這是一段需要換行顯示的長歌詞，確認大字體顯示時仍有足夠空間容納兩行文字"),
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
        let barTop = try XCTUnwrap((Int(Double(rep.pixelsHigh) * 0.1)..<rep.pixelsHigh).first { y in
            stride(from: 0.15, through: 0.85, by: 0.02).allSatisfy { fraction in
                let color = rep.colorAt(x: Int(Double(rep.pixelsWide) * fraction), y: y)?.usingColorSpace(.deviceRGB)
                return (color?.redComponent ?? 0) > 0.07
            }
        })
        XCTAssertLessThan(bottom + 8, Double(barTop), "Preview text must end above the progress bar: \(style), font \(appearance.fontSize)")
        if longLyrics {
            let translated = try XCTUnwrap(request.results?.first {
                $0.topCandidates(1).first?.string.contains("TRANSLATION") == true
            })
            XCTAssertGreaterThan(translated.boundingBox.minY, preview.boundingBox.maxY,
                                 "Translation and next lyric must occupy separate rows")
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
