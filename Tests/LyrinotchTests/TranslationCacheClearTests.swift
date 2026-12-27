import AppKit
import SwiftUI
import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class TranslationCacheClearTests: XCTestCase {
    @MainActor
    func testTranslationTargetOverridesSourceConversionOnBothDisplays() async throws {
        _ = NSApplication.shared
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let first = expectation(description: "First translation displayed")
        let second = expectation(description: "Changed target displayed")
        let providerText = "歌\u{8BCD}"
        let model = try makeModel { line, target in
            if line == "Next" {
                (target == "zh-CN" ? first : second).fulfill()
            }
            return providerText
        }
        defer { model.stop() }
        model.setTranslationTargetLanguage("zh-CN")
        model.setOverlayVisible(true)
        await fulfillment(of: [first], timeout: 2)
        let windows = NSApp.windows.filter { !existing.contains(ObjectIdentifier($0)) }
        let top = try XCTUnwrap(windows.compactMap {
            $0.contentView as? NSHostingView<StatefulNotchOverlayView>
        }.first)
        let desktop = try XCTUnwrap(windows.compactMap {
            $0.contentView as? NSHostingView<FloatingLyricsView>
        }.first)
        XCTAssertTrue(model.preferences.displayTraditionalChinese)
        XCTAssertEqual(top.rootView.state.content.translationText, providerText)
        XCTAssertEqual(desktop.rootView.content.translation, providerText)

        model.setDisplayTraditionalChinese(false)
        model.setTranslationTargetLanguage("zh-TW")
        await fulfillment(of: [second], timeout: 2)
        XCTAssertEqual(top.rootView.state.content.translationText, "歌詞")
        XCTAssertEqual(desktop.rootView.content.translation, "歌詞")
    }

    @MainActor
    func testManualClearRemovesHiddenLyricsAndTranslation() async throws {
        try await assertHiddenContentRemoved { $0.clearStoredManualLyrics() }
    }

    @MainActor
    func testFullClearRemovesHiddenLyricsAndTranslation() async throws {
        try await assertHiddenContentRemoved { $0.clearStoredLyricsAndOffsets() }
    }

    @MainActor
    private func assertHiddenContentRemoved(_ clear: (AppModel) -> Void) async throws {
        _ = NSApplication.shared
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let displayed = expectation(description: "First translation reached both views")
        let model = try makeModel { line, _ in
            if line == "Next" { displayed.fulfill() }
            return "Translated \(line)"
        }
        defer { model.stop() }
        model.setOverlayVisible(true)
        await fulfillment(of: [displayed], timeout: 2)
        model.lastTrackKey = "ready|" + TrackIdentity(track: model.nowPlaying.track, source: .spotify).storageKey
        await model.startArtworkFetch(for: model.nowPlaying)?.value
        let windows = NSApp.windows.filter { !existing.contains(ObjectIdentifier($0)) }
        let top = try XCTUnwrap(windows.compactMap {
            $0.contentView as? NSHostingView<StatefulNotchOverlayView>
        }.first)
        let desktop = try XCTUnwrap(windows.compactMap {
            $0.contentView as? NSHostingView<FloatingLyricsView>
        }.first)
        XCTAssertEqual(top.rootView.state.content.lines.first?.text, "First")
        XCTAssertEqual(top.rootView.state.content.translationText, "Translated First")
        XCTAssertNotNil(top.rootView.state.content.artwork)
        XCTAssertEqual(desktop.rootView.content.text, "First")
        XCTAssertEqual(desktop.rootView.content.translation, "Translated First")
        model.setOverlayVisible(false)
        model.setFloatingLyricsWindowVisible(false)

        clear(model)
        XCTAssertTrue(top.rootView.state.content.lines.isEmpty)
        XCTAssertNil(top.rootView.state.content.translationText)
        XCTAssertNil(top.rootView.state.content.artwork)
        XCTAssertTrue(desktop.rootView.content.text.isEmpty)
        XCTAssertNil(desktop.rootView.content.translation)
        XCTAssertNil(desktop.rootView.content.highlightedPrefix)
        XCTAssertFalse(top.window?.isVisible == true)
        XCTAssertFalse(desktop.window?.isVisible == true)
        await model.waitForManualTimelinePersistence()
    }

    @MainActor
    func testClearingCachesStopsPendingTranslationFromPrefetchingNextLine() async throws {
        let started = expectation(description: "Current line requested")
        let returned = expectation(description: "Current line returned after cache clear")
        var pending: CheckedContinuation<Void, Never>?
        var requested: [String] = []
        let model = try makeModel { line, _ in
            requested.append(line)
            if requested.count == 1 {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    pending = continuation
                    started.fulfill()
                }
                returned.fulfill()
            }
            return "translated"
        }
        defer { model.stop() }
        await fulfillment(of: [started], timeout: 2)

        model.clearLyricsCaches()
        await model.waitForManualTimelinePersistence()
        pending?.resume()
        await fulfillment(of: [returned], timeout: 2)
        XCTAssertEqual(requested, ["First"])
    }

    @MainActor
    func testClearingCachesPreservesDisplayedTranslation() async throws {
        let displayed = expectation(description: "Next line requested after displaying the first")
        let model = try makeModel { line, _ in
            if line == "Next" { displayed.fulfill() }
            return "Translated \(line)"
        }
        defer { model.stop() }
        await fulfillment(of: [displayed], timeout: 2)
        XCTAssertEqual(model.currentTranslation, "Translated First")

        model.clearLyricsCaches()
        await model.waitForManualTimelinePersistence()
        XCTAssertEqual(model.currentTranslation, "Translated First")
    }

    func testManualLyricsConfirmationMentionsTranslationCache() throws {
        let message = try XCTUnwrap(L10n.zhHant["data.manual.message"])
        XCTAssertTrue(message.contains("翻譯快取"))
        XCTAssertTrue(message.contains("原文") && message.contains("譯文"))
    }

    @MainActor
    private func makeModel(
        translate: @escaping @MainActor (String, String) async -> String?
    ) throws -> AppModel {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "Requires a screen for the desktop lyrics panel")
        let store = PreferencesStore.ephemeral()
        store.save(AppPreferences(isOverlayVisible: false, hideInFullscreen: false, showTranslation: true))
        let model = AppModel(
            store: store, lyricsService: LyricsService(pinnedLyricsStore: .ephemeral()),
            trackOffsetStore: .ephemeral(), tapSyncStore: .ephemeral(),
            nowPlayingSnapshotOverride: { .noTrack },
            artworkImageOverride: { _, _ in NSImage(size: NSSize(width: 8, height: 8)) },
            translate: translate
        )
        let track = Track(id: "cache", name: "Song", artist: "Artist", album: nil,
                          duration: 180, position: 0, isPlaying: false)
        model.nowPlaying = NowPlayingSnapshot(availability: .ready, track: track, source: .spotify)
        model.lyrics = LyricsSnapshot(availability: .synced, lines: [
            LyricLine(time: 0, text: "First"), LyricLine(time: 5, text: "Next")
        ], source: "lrclib")
        model.setFloatingLyricsWindowVisible(true)
        return model
    }
}
