import Foundation

/// Pure presentation timer with an injectable clock (every call receives the current `Date`).
public struct TimerModel: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case running
        case paused
    }

    public private(set) var state: State
    private var accumulated: TimeInterval
    private var runningSince: Date?

    public init() {
        state = .idle
        accumulated = 0
        runningSince = nil
    }

    /// Starts (from idle) or resumes (from paused). No-op while running.
    public mutating func start(at now: Date) {
        guard state != .running else { return }
        runningSince = now
        state = .running
    }

    /// Pauses a running timer, banking the elapsed time. No-op otherwise.
    public mutating func pause(at now: Date) {
        guard state == .running, let since = runningSince else { return }
        accumulated += max(0, now.timeIntervalSince(since))
        runningSince = nil
        state = .paused
    }

    /// Start/resume when idle or paused, pause when running.
    public mutating func toggle(at now: Date) {
        if state == .running {
            pause(at: now)
        } else {
            start(at: now)
        }
    }

    /// Back to idle with zero elapsed time.
    public mutating func reset() {
        state = .idle
        accumulated = 0
        runningSince = nil
    }

    public func elapsed(at now: Date) -> TimeInterval {
        guard state == .running, let since = runningSince else { return accumulated }
        return accumulated + max(0, now.timeIntervalSince(since))
    }

    /// Largest displayed magnitude: 999:59:59.
    public static let maxDisplayedSeconds = 999 * 3600 + 59 * 60 + 59

    /// `MM:SS` below one hour, `H:MM:SS` from one hour. Fractions are truncated; negative values get a `-` prefix.
    /// Magnitudes beyond `maxDisplayedSeconds` are clamped; NaN and infinities give `00:00`.
    public static func format(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "00:00" }
        let negative = interval <= -1
        let total = Int(min(abs(interval).rounded(.down), Double(maxDisplayedSeconds)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        let sign = negative ? "-" : ""
        if hours > 0 {
            return sign + "\(hours):" + twoDigits(minutes) + ":" + twoDigits(seconds)
        }
        return sign + twoDigits(minutes) + ":" + twoDigits(seconds)
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
