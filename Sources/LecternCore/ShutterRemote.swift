import Foundation

/// Decisions about Bluetooth camera-shutter remotes, kept free of IOKit so they can be tested.
///
/// These remotes pose as a keyboard plus a consumer-control device and send Volume Up / Volume Down on each
/// press (alternating). Lectern takes the device over (so the Mac volume does not change) and turns presses into
/// "next slide" (one press) and "previous slide" (two quick presses), see `ShutterPressDecoder`.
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

    /// Whether one HID input value is a press: Volume Increment or Volume Decrement on the Consumer page, with
    /// value 1. Releases (0), other usages and the report-level elements (usage 0xffffffff) are not.
    public static func isPress(usagePage: Int, usage: Int, value: Int) -> Bool {
        guard usagePage == consumerPage, value == 1 else { return false }
        return usage == volumeIncrement || usage == volumeDecrement
    }
}

/// Turns presses into commands: one press is `.next` once `doublePressWindow` has passed without another, and two
/// presses within the window are `.previous` at once (the first press is dropped, so a double press goes back
/// exactly one page). Time is injected (any monotonic clock, in seconds), so no timers are needed to test it.
public struct ShutterPressDecoder: Equatable, Sendable {
    /// How long a press waits for a second one, measured from its press-down.
    public static let doublePressWindow: TimeInterval = 0.25

    private var pendingSince: TimeInterval?

    public init() {}

    /// When the pending press becomes `.next` (call `expire(at:)` then), or nil when no press is pending.
    public var deadline: TimeInterval? {
        pendingSince.map { $0 + Self.doublePressWindow }
    }

    /// A press at `time`. Returns `.previous` when it is the second press inside the window. Otherwise nil, and
    /// the press is pending with a deadline. A pending press whose window has already ended is replaced, so the
    /// caller should have called `expire(at:)` first.
    public mutating func press(at time: TimeInterval) -> KeyCommand? {
        if let deadline, time < deadline {
            pendingSince = nil
            return .previous
        }
        pendingSince = time
        return nil
    }

    /// `.next` when a pending press's window has ended at `time`; nil when nothing is pending or it has not.
    public mutating func expire(at time: TimeInterval) -> KeyCommand? {
        guard let deadline, time >= deadline else { return nil }
        pendingSince = nil
        return .next
    }

    /// Drops the pending press without a command.
    public mutating func reset() {
        pendingSince = nil
    }
}
