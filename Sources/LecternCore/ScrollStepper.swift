import Foundation

/// Phase of a scroll gesture or of its momentum (the platform-independent shape of `NSEvent.Phase`).
public enum ScrollPhase: Equatable, Sendable {
    /// The event carries no phase (a mouse wheel, or the field is not in use).
    case absent
    case mayBegin
    case began
    case stationary
    case changed
    case ended
    case cancelled
}

/// One scroll-wheel event. `deltaY` follows `NSEvent.scrollingDeltaY`, which already honours the user's
/// "natural scrolling" setting: negative means "scroll down" (toward later content), positive "scroll up".
public struct ScrollSample: Equatable, Sendable {
    public var deltaX: Double
    public var deltaY: Double
    public var phase: ScrollPhase
    public var momentum: ScrollPhase

    public init(deltaX: Double = 0, deltaY: Double = 0, phase: ScrollPhase = .absent, momentum: ScrollPhase = .absent) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.phase = phase
        self.momentum = momentum
    }
}

public enum ScrollStep: Equatable, Sendable {
    case next
    case previous
}

/// Turns scroll events over the slide into page steps.
///
/// - A discrete wheel notch (no phase, no momentum) is one page, in the direction of its vertical delta.
/// - A trackpad gesture is one page: the vertical deltas of the gesture accumulate and the step happens once,
///   when their sum passes `threshold` and is larger than the accumulated horizontal movement. The rest of
///   the gesture and the whole momentum phase after it are ignored; a new touch (`began`) starts afresh.
/// - Horizontal-dominant scrolling never steps.
public struct ScrollStepper: Sendable {
    /// Accumulated vertical distance (in points) of one gesture that counts as a page step.
    public let threshold: Double
    private var sumX = 0.0
    private var sumY = 0.0
    private var fired = false

    public init(threshold: Double = 30) {
        self.threshold = threshold
    }

    public mutating func feed(_ sample: ScrollSample) -> ScrollStep? {
        // Momentum belongs to a gesture that already had its chance.
        if sample.momentum != .absent { return nil }
        switch sample.phase {
        case .absent:
            return Self.step(for: sample.deltaY, dominatesOver: sample.deltaX)
        case .mayBegin, .stationary:
            return nil
        case .began:
            reset()
            return accumulate(sample)
        case .changed:
            return accumulate(sample)
        case .ended, .cancelled:
            reset()
            return nil
        }
    }

    private mutating func accumulate(_ sample: ScrollSample) -> ScrollStep? {
        guard !fired else { return nil }
        sumX += sample.deltaX
        sumY += sample.deltaY
        guard abs(sumY) >= threshold, abs(sumY) > abs(sumX) else { return nil }
        fired = true
        return sumY < 0 ? .next : .previous
    }

    private mutating func reset() {
        sumX = 0
        sumY = 0
        fired = false
    }

    private static func step(for deltaY: Double, dominatesOver deltaX: Double) -> ScrollStep? {
        guard deltaY != 0, abs(deltaY) > abs(deltaX) else { return nil }
        return deltaY < 0 ? .next : .previous
    }
}
