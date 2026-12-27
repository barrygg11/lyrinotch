import AppKit
import SwiftUI
import LyrinotchCore

/// The preview uses SwiftUI's top-left origin, while NSPanel uses the bottom-left.
/// Map the space left for movement (not the screen size) to keep all edges reachable.
struct DesktopPreviewLayout {
    let display: FloatingLyricsDisplay
    var screen: CGRect { display.visibleFrame }
    let frame: CGRect
    let sampleSize: CGSize
    let scale: CGFloat
    let canvas: CGSize

    init?(
        canvas: CGSize, sampleSize: CGSize, windowSize: CGSize,
        savedPosition: FloatingLyricsWindowPosition?, displays: [FloatingLyricsDisplay]
    ) {
        guard let layout = FloatingLyricsWindowLayout(
            size: windowSize, savedPosition: savedPosition, displays: displays
        ) else { return nil }
        self.canvas = canvas
        self.display = layout.display
        self.frame = layout.frame
        self.sampleSize = sampleSize
        self.scale = min(1, canvas.width * 0.84 / sampleSize.width, canvas.height * 0.82 / sampleSize.height)
    }

    private var space: CGSize {
        CGSize(width: max(0, canvas.width - sampleSize.width * scale),
               height: max(0, canvas.height - sampleSize.height * scale))
    }

    private var travel: CGSize {
        CGSize(width: max(0, screen.width - frame.width), height: max(0, screen.height - frame.height))
    }

    func origin(movedBy delta: CGSize) -> CGPoint {
        let x = travel.width > 0 ? (frame.minX - screen.minX) / travel.width : 0.5
        let y = travel.height > 0 ? (screen.maxY - frame.maxY) / travel.height : 0.5
        return CGPoint(
            x: min(space.width, max(0, x * space.width + delta.width)),
            y: min(space.height, max(0, y * space.height + delta.height))
        )
    }

    func position(movedBy delta: CGSize) -> FloatingLyricsWindowPosition {
        let point = origin(movedBy: delta)
        let origin = CGPoint(
            x: space.width > 0 ? screen.minX + point.x / space.width * travel.width : frame.minX,
            y: space.height > 0 ? screen.minY + (1 - point.y / space.height) * travel.height : frame.minY
        )
        return display.position(of: CGRect(origin: origin, size: frame.size))
    }
}

@MainActor
struct DesktopLyricsPreview: View {
    @Bindable var model: AppModel
    let showsTranslation: Bool
    let theme: LyricsTheme
    let samplePosition: TimeInterval
    @State private var screens = FloatingLyricsDisplay.connected
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        let preferences = previewPreferences
        let line = WordTimingSample.line
        let content = FloatingLyricsContent(
            text: line.text,
            translation: showsTranslation ? L10n.t("preview.translated_lyric") : nil,
            preferences: preferences, previewTranslation: showsTranslation,
            highlightedPrefix: preferences.appearance.highlightsWords ? line.highlightedPrefix(at: samplePosition) : nil
        )
        let actual = FloatingLyricsContent(text: "", translation: nil, preferences: preferences)
        GeometryReader { geometry in
            if let layout = DesktopPreviewLayout(
                canvas: geometry.size, sampleSize: content.preferredSize(preferences.floatingLyricsWindowSize),
                windowSize: actual.preferredSize(preferences.floatingLyricsWindowSize),
                savedPosition: preferences.floatingLyricsWindowPosition, displays: screens
            ) {
                let origin = layout.origin(movedBy: drag)
                FloatingLyricsView(content: content, showsResizeHandle: false)
                    .frame(width: layout.sampleSize.width, height: layout.sampleSize.height)
                    .scaleEffect(layout.scale, anchor: .topLeading)
                    .frame(width: layout.sampleSize.width * layout.scale,
                           height: layout.sampleSize.height * layout.scale, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation }
                            .onEnded { move($0.translation, in: layout) }
                    )
                    .focusable(!content.isLocked)
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: move(CGSize(width: -5, height: 0), in: layout)
                        case .right: move(CGSize(width: 5, height: 0), in: layout)
                        case .up: move(CGSize(width: 0, height: -5), in: layout)
                        case .down: move(CGSize(width: 0, height: 5), in: layout)
                        default: break
                        }
                    }
                    .allowsHitTesting(!content.isLocked)
                    .accessibilityHint(Text(L10n.t(content.isLocked ? "floating_lyrics.lock_help" : "preview.drag")))
                    .offset(x: origin.x, y: origin.y)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = FloatingLyricsDisplay.connected
        }
    }

    private var previewPreferences: AppPreferences {
        var preferences = model.preferences
        preferences.appearance.theme = theme
        return preferences
    }

    private func move(_ delta: CGSize, in layout: DesktopPreviewLayout) {
        guard !model.preferences.floatingLyricsLocked else { return }
        model.setFloatingLyricsWindowPosition(layout.position(movedBy: delta))
    }
}
