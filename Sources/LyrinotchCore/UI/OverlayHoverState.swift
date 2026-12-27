import Foundation

public enum OverlayHoverMode: String, Codable, CaseIterable, Sendable {
    case immediate, dwell, click

    public var titleKey: String { "hover.mode.\(rawValue)" }
}

/// Monotonic-time state machine shared by the mouse monitor and its scheduled wakeup.
/// Repeated motion within the same region never pushes a pending deadline back.
public struct OverlayHoverState: Sendable {
    public private(set) var mode: OverlayHoverMode
    public private(set) var pointerIsInside: Bool?
    public private(set) var deadline: TimeInterval?
    private var pendingExpanded = false

    public init(mode: OverlayHoverMode = .dwell) {
        self.mode = mode
    }

    public mutating func move(inside: Bool, at time: TimeInterval) -> Bool? {
        guard pointerIsInside != inside else { return nil }
        pointerIsInside = inside
        deadline = nil
        if inside {
            switch mode {
            case .immediate: return true
            case .click: return nil
            case .dwell:
                pendingExpanded = true
                deadline = time + 0.2
            }
        } else {
            pendingExpanded = false
            deadline = time + 0.35
        }
        return nil
    }

    public mutating func click(inside: Bool) -> Bool {
        pointerIsInside = inside
        deadline = nil
        return inside
    }

    public mutating func consumeTransition(at time: TimeInterval) -> Bool? {
        guard let deadline, time >= deadline else { return nil }
        self.deadline = nil
        return pendingExpanded
    }

    /// Cancel a pending dwell without forgetting the current pointer region.
    /// Motion inside the same region stays inert until a genuine new entry.
    package mutating func dismiss() {
        deadline = nil
    }

    public mutating func reset(mode: OverlayHoverMode? = nil) {
        if let mode { self.mode = mode }
        pointerIsInside = nil
        deadline = nil
    }
}
