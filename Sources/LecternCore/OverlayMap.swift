import Foundation

/// Logical-slide structure over physical pages.
///
/// A page with `overlay == 0` starts a logical slide; following pages with `overlay > 0` belong to it.
/// Hidden pages are skipped by every "visible" query. Indices outside `0..<count` are clamped by the
/// `logicalSlide*` queries; for an empty map they return 0.
public struct OverlayMap: Equatable, Sendable {
    public let overlays: [Int]
    public let hidden: [Bool]

    public var count: Int { overlays.count }

    /// `hidden` is padded with `false` / truncated to `overlays.count`.
    public init(overlays: [Int], hidden: [Bool] = []) {
        self.overlays = overlays
        var h = Array(hidden.prefix(overlays.count))
        if h.count < overlays.count {
            h.append(contentsOf: repeatElement(false, count: overlays.count - h.count))
        }
        self.hidden = h
    }

    /// Every page is its own logical slide and visible (no pdfpc data).
    public init(pageCount: Int) {
        self.init(overlays: Array(repeating: 0, count: max(0, pageCount)))
    }

    public func isHidden(_ index: Int) -> Bool {
        guard hidden.indices.contains(index) else { return false }
        return hidden[index]
    }

    private func isVisible(_ index: Int) -> Bool {
        overlays.indices.contains(index) && !hidden[index]
    }

    private func clamped(_ index: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    /// First page (hidden or not) of the logical slide containing `index`.
    public func logicalSlideStart(of index: Int) -> Int {
        var i = clamped(index)
        while i > 0 && overlays[i] > 0 { i -= 1 }
        return i
    }

    /// Last page (hidden or not) of the logical slide containing `index`.
    public func logicalSlideEnd(of index: Int) -> Int {
        var i = clamped(index)
        while i + 1 < count && overlays[i + 1] > 0 { i += 1 }
        return i
    }

    public func nextVisible(after index: Int) -> Int? {
        var i = max(index + 1, 0)
        while i < count {
            if isVisible(i) { return i }
            i += 1
        }
        return nil
    }

    public func previousVisible(before index: Int) -> Int? {
        var i = min(index - 1, count - 1)
        while i >= 0 {
            if isVisible(i) { return i }
            i -= 1
        }
        return nil
    }

    /// `index` itself if visible, else the next visible page after it.
    public func nearestVisible(atOrAfter index: Int) -> Int? {
        nextVisible(after: index - 1)
    }

    public var firstVisible: Int? { nextVisible(after: -1) }
    public var lastVisible: Int? { previousVisible(before: count) }

    /// First visible page of the next logical slide that has any visible page.
    public func nextLogical(after index: Int) -> Int? {
        nextVisible(after: logicalSlideEnd(of: index))
    }

    /// First visible page of the nearest previous logical slide that has any visible page
    /// (always a different slide than the one containing `index`).
    public func previousLogical(before index: Int) -> Int? {
        var end = logicalSlideStart(of: index) - 1
        while end >= 0 {
            let start = logicalSlideStart(of: end)
            if let page = nearestVisible(atOrAfter: start), page <= end {
                return page
            }
            end = start - 1
        }
        return nil
    }
}
