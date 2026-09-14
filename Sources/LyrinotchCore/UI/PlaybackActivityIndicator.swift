import Foundation

#if canImport(SwiftUI)
import SwiftUI
import AppKit
import QuartzCore

/// Equalizer bars for Dynamic Island–style media chrome (usually on the trailing edge).
public struct PlaybackActivityIndicator: View {
    public var isPlaying: Bool
    public var isActive: Bool
    /// Compact bars for tight island height.
    public var compact: Bool
    public var isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isPlaying: Bool, isActive: Bool = true, compact: Bool = false, isAnimating: Bool = true) {
        self.isPlaying = isPlaying
        self.isActive = isActive
        self.compact = compact
        self.isAnimating = isAnimating
    }

    public var body: some View {
        Group {
            if isPlaying {
                SmoothEqualizer(compact: compact, paused: reduceMotion || !isAnimating)
            } else if isActive {
                // Idle: short static bars so the pill keeps balance when paused mid-transition.
                SmoothEqualizer(compact: compact, paused: true)
                    .opacity(0.35)
            } else {
                Color.clear
            }
        }
        .frame(width: compact ? 16 : 20, height: compact ? 14 : 16)
        .accessibilityLabel(
            L10n.t(isPlaying ? "playback.playing" : "playback.paused")
        )
    }
}

// MARK: - Smooth equalizer

/// The compositor animates four tiny layers without a SwiftUI TimelineView
/// evaluating and laying out the overlay on every animation frame.
private struct SmoothEqualizer: NSViewRepresentable {
    var compact: Bool = false
    var paused: Bool = false

    func makeNSView(context: Context) -> EqualizerBarsView {
        let view = EqualizerBarsView(frame: .zero)
        view.configure(compact: compact, paused: paused)
        return view
    }

    func updateNSView(_ view: EqualizerBarsView, context: Context) {
        view.configure(compact: compact, paused: paused)
    }

    static func dismantleNSView(_ view: EqualizerBarsView, coordinator: ()) {
        view.configure(compact: true, paused: true)
    }
}

@MainActor
final class EqualizerBarsView: NSView {
    private(set) var bars: [CAGradientLayer] = []
    private var configuration: (compact: Bool, paused: Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for _ in 0..<4 {
            let bar = CAGradientLayer()
            bar.colors = [NSColor.white.withAlphaComponent(0.98).cgColor,
                          NSColor.white.withAlphaComponent(0.72).cgColor]
            bar.startPoint = CGPoint(x: 0.5, y: 1)
            bar.endPoint = CGPoint(x: 0.5, y: 0)
            bar.masksToBounds = true
            layer?.addSublayer(bar)
            bars.append(bar)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(compact: Bool, paused: Bool) {
        if let configuration, configuration.compact == compact, configuration.paused == paused { return }
        configuration = (compact, paused)
        let width = compact ? 2.0 : 2.2
        let minimum = compact ? 2.5 : 3.0
        let maximum = compact ? 12.0 : 13.0
        let staticLevels = [0.45, 0.9, 0.55, 0.75]
        let speeds = [1.15, 1.45, 1.05, 1.35]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: "equalizer")
            bar.cornerRadius = width / 2
            bar.bounds = CGRect(x: 0, y: 0, width: width,
                                height: minimum + (maximum - minimum) * staticLevels[index])
            if !paused {
                let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
                animation.values = (0...60).map { step -> Double in
                    let phase = Double(step) / 60 * .pi * 2 + Double(index) * 0.9
                    let mixed = sin(phase) * 0.65 + sin(phase * 2) * 0.35
                    let normalized = (mixed + 1) / 2
                    let eased = 0.15 + 0.85 * normalized * normalized * (3 - 2 * normalized)
                    return minimum + (maximum - minimum) * eased
                }
                animation.duration = 2.6 / speeds[index]
                animation.repeatCount = .infinity
                animation.calculationMode = .linear
                bar.add(animation, forKey: "equalizer")
            }
        }
        CATransaction.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let compact = configuration?.compact ?? false
        let width = compact ? 2.0 : 2.2
        let spacing = compact ? 1.6 : 2.0
        let total = 4 * width + 3 * spacing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.position = CGPoint(x: (bounds.width - total) / 2 + width / 2 + Double(index) * (width + spacing),
                                   y: bounds.midY)
        }
        CATransaction.commit()
    }
}

#endif
