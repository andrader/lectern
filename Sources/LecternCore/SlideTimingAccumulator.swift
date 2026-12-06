import Foundation

/// Accumulates how long each logical slide (and each physical page) is shown while the presentation timer runs.
///
/// Pure value type with an injectable clock: every mutating call takes the current `Date`, like `TimerModel`.
/// The owner mirrors the timer into it (`start`, `pause`, `reset`) and reports every page change together with
/// the first page of the page's logical slide (`OverlayMap.logicalSlideStart(of:)`).
///
/// A visit is a contiguous run of counted time on one logical slide: it is counted when time starts accumulating
/// on a slide that differs from the slide of the previous run, or for the first run after creation or `reset()`.
/// Pausing and resuming on the same slide, or moving between overlay pages of one slide, is not a new visit.
/// A clock that goes backwards counts as zero elapsed time and re-anchors.
public struct SlideTimingAccumulator: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// First page (0-based) of the logical slide.
        public let slideStart: Int
        public let seconds: TimeInterval
        public let visits: Int

        public init(slideStart: Int, seconds: TimeInterval, visits: Int) {
            self.slideStart = slideStart
            self.seconds = seconds
            self.visits = visits
        }
    }

    private var running = false
    private var anchor: Date?
    private var page: Int?
    private var slide: Int?
    private var lastRunSlide: Int?
    private var pageTotals: [Int: TimeInterval] = [:]
    private var slideTotals: [Int: TimeInterval] = [:]
    private var visitCounts: [Int: Int] = [:]

    public init() {}

    // MARK: - Mutations

    /// The timer started or resumed. No-op while already counting.
    public mutating func start(at now: Date) {
        guard !running else { return }
        running = true
        anchor = now
        beginRunIfNeeded()
    }

    /// The timer paused: banks the elapsed time. No-op when not counting.
    public mutating func pause(at now: Date) {
        guard running else { return }
        bank(at: now)
        running = false
        anchor = nil
    }

    /// The timer was reset: clears every total and visit and stops counting. The current page is kept.
    public mutating func reset() {
        running = false
        anchor = nil
        lastRunSlide = nil
        pageTotals = [:]
        slideTotals = [:]
        visitCounts = [:]
    }

    /// The shown page changed (also used for the initial page). `slideStart` is the first page of its logical slide.
    public mutating func pageChanged(to page: Int, slideStart: Int, at now: Date) {
        bank(at: now)
        self.page = page
        slide = slideStart
        beginRunIfNeeded()
    }

    private mutating func bank(at now: Date) {
        guard running else { return }
        if let anchor, let page, let slide {
            let delta = max(0, now.timeIntervalSince(anchor))
            pageTotals[page, default: 0] += delta
            slideTotals[slide, default: 0] += delta
        }
        anchor = now
    }

    private mutating func beginRunIfNeeded() {
        guard running, let slide, slide != lastRunSlide else { return }
        visitCounts[slide, default: 0] += 1
        lastRunSlide = slide
    }

    // MARK: - Queries

    public var isCounting: Bool { running }

    /// First page of the slide currently shown, nil before the first `pageChanged`.
    public var currentSlideStart: Int? { slide }

    private func liveSeconds(at now: Date) -> TimeInterval {
        guard running, let anchor else { return 0 }
        return max(0, now.timeIntervalSince(anchor))
    }

    public func seconds(forSlideStart start: Int, at now: Date) -> TimeInterval {
        (slideTotals[start] ?? 0) + (running && slide == start ? liveSeconds(at: now) : 0)
    }

    public func seconds(forPage index: Int, at now: Date) -> TimeInterval {
        (pageTotals[index] ?? 0) + (running && page == index ? liveSeconds(at: now) : 0)
    }

    public func currentSlideSeconds(at now: Date) -> TimeInterval {
        slide.map { seconds(forSlideStart: $0, at: now) } ?? 0
    }

    public func visits(forSlideStart start: Int) -> Int { visitCounts[start] ?? 0 }

    /// Per-slide totals for every slide with time or visits, ascending by slide start.
    public func entries(at now: Date) -> [Entry] {
        let starts = Set(slideTotals.keys).union(visitCounts.keys).union(slide.map { [$0] } ?? [])
        return starts.sorted().compactMap { start in
            let secs = seconds(forSlideStart: start, at: now)
            let visits = visits(forSlideStart: start)
            guard secs > 0 || visits > 0 else { return nil }
            return Entry(slideStart: start, seconds: secs, visits: visits)
        }
    }

    /// Per-page totals for every page with time, including the live part of the current page.
    public func pageSeconds(at now: Date) -> [Int: TimeInterval] {
        var result = pageTotals
        if running, let page { result[page, default: 0] += liveSeconds(at: now) }
        return result.filter { $0.value > 0 }
    }
}
