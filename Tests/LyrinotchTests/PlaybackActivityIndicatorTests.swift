import AppKit
import QuartzCore
import XCTest
@testable import LyrinotchCore

final class PlaybackActivityIndicatorTests: XCTestCase {
    @MainActor
    func testEqualizerUsesBoundedCompositorAnimationsAndStopsWhenPaused() {
        let view = EqualizerBarsView(frame: NSRect(x: 0, y: 0, width: 16, height: 14))
        view.configure(compact: true, paused: false)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.bars.count, 4)
        for bar in view.bars {
            let animation = bar.animation(forKey: "equalizer") as? CAKeyframeAnimation
            XCTAssertEqual(animation?.keyPath, "bounds.size.height")
            XCTAssertEqual(animation?.values?.count, 61)
            let values = animation?.values as? [Double] ?? []
            XCTAssertTrue(values.allSatisfy { $0 >= 2.5 && $0 <= 12 })
            XCTAssertEqual(values.first ?? 0, values.last ?? 1, accuracy: 0.00001)
        }
        view.configure(compact: true, paused: true)
        XCTAssertTrue(view.bars.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
        view.configure(compact: true, paused: false)
        XCTAssertTrue(view.bars.allSatisfy { $0.animation(forKey: "equalizer") != nil })
    }
}
