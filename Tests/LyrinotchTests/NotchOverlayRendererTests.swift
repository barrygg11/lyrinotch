import XCTest
@testable import Lyrinotch
@testable import LyrinotchCore

final class NotchOverlayRendererTests: XCTestCase {
    @MainActor
    func testCollapsedRendersOnlyChangedWordsAndThemeEvenWhenSeekingBackwards() {
        var content = makeContent(position: 0, style: .notchIsland)
        content.lines = LRCParser.parse("[00:00]A<00:01>B<00:02>C")
        content.lyricsAvailability = .synced
        let state = NotchOverlayViewState(content: content)
        for position in [0.25, 0.5, 1, 1.25, 2, 2.1, 1.5] {
            content.position = position
            state.update(content)
        }
        XCTAssertEqual(state.publicationCount, 3)
        content.appearance.theme = .dusk
        state.update(content)
        XCTAssertEqual(state.publicationCount, 4)
        content.appearance.highlightsWords = false
        state.update(content)
        content.position = 2.5
        state.update(content)
        XCTAssertEqual(state.publicationCount, 5)
    }

    @MainActor
    func testCollapsedIgnoresPollPositionButPublishesLyricsCountdownAndExpansion() {
        var content = makeContent(position: 0, style: .notchIsland)
        content.track.isPlaying = true
        content.lyricsAvailability = .synced
        content.lines = [
            LyricLine(time: 0, text: "First"),
            LyricLine(time: 5, text: ""),
            LyricLine(time: 8, text: "Second")
        ]
        let state = NotchOverlayViewState(content: content)
        for tick in 1..<100 {
            content.position = Double(tick) * 0.05
            content.track.position = content.position
            content.track.positionSampledAt = Date()
            state.update(content)
        }
        XCTAssertEqual(state.publicationCount, 0)
        content.position = 5
        state.update(content)
        XCTAssertEqual(state.publicationCount, 1)
        content.position = 6
        state.update(content)
        XCTAssertEqual(state.publicationCount, 2)
        content.translationText = "Translated"
        state.update(content)
        XCTAssertEqual(state.publicationCount, 3)
        content.islandMode = .expanded
        state.update(content)
        content.position = 6.05
        state.update(content)
        XCTAssertEqual(state.publicationCount, 5)
        XCTAssertEqual(state.content.position, 6.05)
        content.isPresentationActive = false
        state.update(content)
        XCTAssertEqual(state.publicationCount, 6)
        XCTAssertFalse(state.content.isPresentationActive)
    }

    @MainActor
    func testContentUpdatesPreserveHostingViewAndRootStateIdentity() {
        let renderer = NotchOverlayRenderer(
            content: makeContent(position: 0, style: .notchIsland),
            callbacks: NotchOverlayCallbacks()
        )
        let hostingView = renderer.hostingView
        let rootState = hostingView.rootView.state

        renderer.update(makeContent(position: 42, style: .floatingHUD))

        XCTAssertTrue(hostingView === renderer.hostingView)
        XCTAssertTrue(rootState === renderer.state)
        XCTAssertTrue(hostingView.rootView.state === rootState)
        XCTAssertEqual(renderer.state.content.position, 42)
        XCTAssertEqual(renderer.state.content.presentationStyle, .floatingHUD)
    }

    @MainActor
    func testStableRootCallbacksObserveLatestControllerCallbackTarget() {
        var playPauseCount = 0
        var callback: (() -> Void)? = { playPauseCount += 1 }
        let renderer = NotchOverlayRenderer(
            content: makeContent(position: 0, style: .notchIsland),
            callbacks: NotchOverlayCallbacks(onPlayPause: { callback?() })
        )
        let originalRoot = renderer.hostingView.rootView

        renderer.update(makeContent(position: 1, style: .floatingHUD))
        callback = { playPauseCount += 10 }
        originalRoot.callbacks.onPlayPause?()

        XCTAssertEqual(playPauseCount, 10)
        XCTAssertTrue(renderer.hostingView.rootView.state === originalRoot.state)
    }

    @MainActor
    private func makeContent(
        position: TimeInterval,
        style: OverlayPresentationStyle
    ) -> NotchOverlayContent {
        NotchOverlayContent(
            track: .empty,
            lines: [],
            position: position,
            lyricsAvailability: .skipped,
            appearance: .default,
            statusMessage: nil,
            islandMode: .collapsed,
            deviceNotchSize: CGSize(width: 180, height: 32),
            hasPhysicalNotch: style == .notchIsland,
            presentationStyle: style,
            expandLocked: false,
            playerSource: nil,
            artwork: nil,
            lyricAccent: nil,
            islandExtraWidth: 0,
            translationText: nil,
            isLoadingLyrics: false,
            syncStatusText: nil,
            trackOffsetSeconds: 0,
            hasTrackOffset: false
        )
    }
}
