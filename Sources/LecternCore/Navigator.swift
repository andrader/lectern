import Foundation

/// Pure navigation state over physical pages. Hidden pages are never landed on (except when every
/// page is hidden, in which case nothing moves). Mutators return `true` when `current` changed.
public struct Navigator: Equatable, Sendable {
    public private(set) var current: Int
    public let map: OverlayMap

    public var pageCount: Int { map.count }

    /// `start` is clamped into range and moved to the nearest visible page (following, else preceding).
    public init(map: OverlayMap, start: Int = 0) {
        self.map = map
        let clamped = map.count > 0 ? min(max(start, 0), map.count - 1) : 0
        current = map.nearestVisible(atOrAfter: clamped)
            ?? map.previousVisible(before: clamped)
            ?? clamped
    }

    public init(pageCount: Int) {
        self.init(map: OverlayMap(pageCount: pageCount))
    }

    /// Next visible page, or nil at the end (the next-slide preview).
    public var preview: Int? { map.nextVisible(after: current) }

    @discardableResult public mutating func next() -> Bool { move(to: map.nextVisible(after: current)) }
    @discardableResult public mutating func previous() -> Bool { move(to: map.previousVisible(before: current)) }
    @discardableResult public mutating func first() -> Bool { move(to: map.firstVisible) }
    @discardableResult public mutating func last() -> Bool { move(to: map.lastVisible) }
    @discardableResult public mutating func nextLogical() -> Bool { move(to: map.nextLogical(after: current)) }
    @discardableResult public mutating func previousLogical() -> Bool { move(to: map.previousLogical(before: current)) }

    /// Jumps to a 0-based page index. Out-of-range indices are clamped; a hidden target lands on the
    /// nearest following visible page, else the nearest preceding one. Label lookup is the caller's job.
    @discardableResult public mutating func go(to index: Int) -> Bool {
        guard map.count > 0 else { return false }
        let clamped = min(max(index, 0), map.count - 1)
        let target = map.nearestVisible(atOrAfter: clamped) ?? map.previousVisible(before: clamped)
        return move(to: target)
    }

    private mutating func move(to target: Int?) -> Bool {
        guard let target, target != current else { return false }
        current = target
        return true
    }
}
