import Foundation

/// Decisions about Bluetooth camera-shutter remotes, kept free of IOKit so they can be tested.
///
/// These remotes pose as a keyboard plus a consumer-control device and send Volume Up / Volume Down on each
/// press (alternating). Lectern takes the device over (so the Mac volume does not change) and turns presses into
/// gestures (tap, double tap, hold), see `ShutterGestureDecoder`, and those into actions, see `RemoteAction`.
public enum ShutterRemote {
    /// Product names that identify a shutter remote when `--remote` is not given. Case-insensitive substrings.
    public static let defaultNames = ["Selfie", "Shutter"]

    public static let consumerPage = 0x0C
    public static let volumeIncrement = 0xE9
    public static let volumeDecrement = 0xEA

    /// Whether a device with this product name is to be taken over: its name contains one of `names`
    /// (case-insensitive). Never matches by vendor, so other keyboards keep their volume keys.
    public static func matches(productName: String?, names: [String] = defaultNames) -> Bool {
        guard let productName, !productName.isEmpty else { return false }
        return names.contains { name in
            !name.isEmpty && productName.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// One HID input value of the button: down (value 1) or up (value 0).
    public enum ButtonEvent: Equatable, Sendable { case down, up }

    /// Classifies one HID input value: Volume Increment or Volume Decrement on the Consumer page is a button
    /// down (value 1) or up (value 0). Other usages, other pages, other values and the report-level elements
    /// (usage 0xffffffff) are nil.
    public static func buttonEvent(usagePage: Int, usage: Int, value: Int) -> ButtonEvent? {
        guard usagePage == consumerPage, usage == volumeIncrement || usage == volumeDecrement else { return nil }
        switch value {
        case 1: return .down
        case 0: return .up
        default: return nil
        }
    }
}

/// What the user did with the button.
public enum RemoteGesture: Equatable, Sendable {
    case tap
    case doubleTap
    /// The button was held: the remote reports one press whose down-to-up lasts ~340 ms however long it is held.
    case hold
}

/// Turns button downs and ups into gestures. Time is injected (any monotonic clock, in seconds), so no timers
/// are needed to test it; the caller schedules one timer for `deadline` and calls `expire(at:)` then.
///
/// - A down starts a pending press with a window of `doublePressWindow`; a second down inside it is
///   `.doubleTap` at once (the pending press is dropped, and its up and the second press's up are ignored).
/// - An up lasting at least `holdDuration` is `.hold` at once.
/// - A tap is reported only when the window has ended and its up (shorter than `holdDuration`) has arrived, so
///   a press still down when the window ends waits for its up, which decides tap or hold.
/// - A press still down `lostUpTimeout` after its down (the up was lost) is a `.hold` at expiry.
public struct ShutterGestureDecoder: Equatable, Sendable {
    /// How long a press waits for a second one, measured from its down.
    public static let doublePressWindow: TimeInterval = 0.25
    /// A press at least this long (down to up) is a hold; taps measure 75-105 ms, holds ~340 ms.
    public static let holdDuration: TimeInterval = 0.2
    /// A press still down this long after its down counts as held (its up must have been lost).
    public static let lostUpTimeout: TimeInterval = 1.0

    private struct Pending: Equatable, Sendable {
        var down: TimeInterval
        /// When the up arrived, if it has (always a short press: a long one is reported at once).
        var up: TimeInterval?
        var windowEnd: TimeInterval { down + ShutterGestureDecoder.doublePressWindow }
    }

    private var pending: Pending?
    /// Ups still to come for presses that were already reported (or dropped): they carry no gesture.
    private var ignoredUps = 0

    public init() {}

    /// When `expire(at:)` can next report something, or nil when no press is pending.
    public var deadline: TimeInterval? {
        guard let pending else { return nil }
        if pending.up != nil { return pending.windowEnd }
        // Still down: nothing to report at the window's end, only the lost-up timeout remains.
        return pending.down + Self.lostUpTimeout
    }

    /// A button down at `time`: `.doubleTap` when it is the second down inside the window, else nil (it is
    /// pending). A pending press whose window has already ended is replaced, so the caller should have called
    /// `expire(at:)` first.
    public mutating func down(at time: TimeInterval) -> RemoteGesture? {
        if let current = pending, time < current.windowEnd {
            ignoredUps = current.up == nil ? 2 : 1
            pending = nil
            return .doubleTap
        }
        // A real button alternates down and up, so an up still owed here was lost.
        ignoredUps = 0
        pending = Pending(down: time)
        return nil
    }

    /// A button up at `time`: `.hold` when the press lasted `holdDuration` or more. A short press becomes a tap
    /// once its window has ended (`expire(at:)`).
    public mutating func up(at time: TimeInterval) -> RemoteGesture? {
        if ignoredUps > 0 {
            ignoredUps -= 1
            return nil
        }
        guard var current = pending, current.up == nil else { return nil }
        if time - current.down >= Self.holdDuration {
            pending = nil
            return .hold
        }
        // Shorter than `holdDuration` < the window, so the window has not ended yet.
        current.up = time
        pending = current
        return nil
    }

    /// What is due at `time`: `.tap` for a short press whose window has ended, `.hold` for a press whose up never
    /// came; nil when nothing is pending or nothing is due yet.
    public mutating func expire(at time: TimeInterval) -> RemoteGesture? {
        guard let current = pending else { return nil }
        if current.up != nil {
            guard time >= current.windowEnd else { return nil }
            pending = nil
            return .tap
        }
        guard time >= current.down + Self.lostUpTimeout else { return nil }
        pending = nil
        ignoredUps = 1  // if the up does turn up after all
        return .hold
    }

    /// Drops the pending press and any owed ups without a gesture.
    public mutating func reset() {
        pending = nil
        ignoredUps = 0
    }
}
