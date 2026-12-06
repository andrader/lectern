import CoreGraphics
import Foundation

/// Byte-bounded LRU cache of rendered pages plus a small render scheduler (two renderers, priority by
/// distance from the focus page). Everything here runs on the main actor; only the rendering itself
/// happens inside `PageRenderer` actors.
@MainActor
final class RenderCache {
    struct Key: Hashable {
        var page: Int
        var size: PixelSize
    }

    struct Stats {
        var hits = 0
        var misses = 0
        var bytes = 0
        var count = 0
        var inflight = 0
        var pending = 0
    }

    private struct Entry {
        let image: CGImage
        let bytes: Int
        var lastUsed: UInt64
    }

    typealias Completion = @MainActor (CGImage?) -> Void

    private var entries: [Key: Entry] = [:]
    private var tick: UInt64 = 0
    private(set) var totalBytes = 0
    private let byteLimit: Int

    private var renderers: [PageRenderer]
    private var freeRenderers: [Int]
    private let rendererCount: Int
    /// Bumped by `replaceDocument`: results of renders started for an earlier document are discarded.
    private var generation = 0
    private var inflight: Set<Key> = []
    private var pending: [Key] = []
    private var waiters: [Key: [Waiter]] = [:]

    private struct Waiter {
        let owner: ObjectIdentifier
        let completion: Completion
    }

    private var sizesByOwner: [ObjectIdentifier: PixelSize] = [:]
    private var prefetchPages: [Int] = []
    private var idleContinuations: [CheckedContinuation<Void, Never>] = []
    private var hits = 0
    private var misses = 0

    init(data: Data, byteLimit: Int = 192_000_000, rendererCount: Int = 2) {
        self.byteLimit = byteLimit
        self.rendererCount = rendererCount
        renderers = (0..<rendererCount).map { _ in PageRenderer(data: data) }
        freeRenderers = Array(0..<rendererCount)
    }

    /// Switches to a new document: drops every cached image, queued job and waiter, and ignores the results of
    /// renders still running for the old one. Registered view sizes are kept; the caller sets the prefetch
    /// pages afterwards and re-requests what its views show.
    func replaceDocument(data: Data) {
        generation += 1
        renderers = (0..<rendererCount).map { _ in PageRenderer(data: data) }
        freeRenderers = Array(0..<rendererCount)
        entries = [:]
        totalBytes = 0
        inflight = []
        pending = []
        waiters = [:]
        prefetchPages = []
        pump()  // wakes `waitUntilIdle` callers: nothing is pending any more
    }

    var stats: Stats {
        Stats(hits: hits, misses: misses, bytes: totalBytes, count: entries.count, inflight: inflight.count, pending: pending.count)
    }

    private var focusPage: Int { prefetchPages.first ?? 0 }

    private var registeredSizes: Set<PixelSize> { Set(sizesByOwner.values) }

    // MARK: - Registration

    /// Declares the size a view currently needs (nil to unregister).
    func setSize(_ size: PixelSize?, forOwner owner: AnyObject) {
        let id = ObjectIdentifier(owner)
        if sizesByOwner[id] == size { return }
        sizesByOwner[id] = size
        if size == nil { dropWaiters(ofOwner: id) }
        enqueuePrefetch()
        evict()
        pump()
    }

    /// Pages to keep warm; the first one is the focus (current) page.
    func setPrefetchPages(_ pages: [Int]) {
        prefetchPages = pages
        enqueuePrefetch()
        evict()
        pump()
    }

    // MARK: - Lookup

    /// Exact-size cache lookup (counts a hit or a miss).
    func image(page: Int, size: PixelSize) -> CGImage? {
        let key = Key(page: page, size: size)
        if var entry = entries[key] {
            tick += 1
            entry.lastUsed = tick
            entries[key] = entry
            hits += 1
            return entry.image
        }
        misses += 1
        return nil
    }

    /// Any cached rendering of the page (largest first), used while the exact size is pending.
    func fallbackImage(page: Int) -> CGImage? {
        entries.filter { $0.key.page == page }.max { $0.value.bytes < $1.value.bytes }?.value.image
    }

    /// Requests a rendering; `completion` runs on the main actor (immediately on a cache hit). Waiters of an
    /// owner are dropped when it unregisters (`setSize(nil, forOwner:)`).
    func request(page: Int, size: PixelSize, owner: AnyObject, completion: @escaping Completion) {
        let key = Key(page: page, size: size)
        if let entry = entries[key] {
            completion(entry.image)
            return
        }
        waiters[key, default: []].append(Waiter(owner: ObjectIdentifier(owner), completion: completion))
        enqueue(key)
        pump()
    }

    private func dropWaiters(ofOwner id: ObjectIdentifier) {
        for key in Array(waiters.keys) {
            let remaining = waiters[key]?.filter { $0.owner != id } ?? []
            waiters[key] = remaining.isEmpty ? nil : remaining
        }
    }

    /// Suspends until nothing is pending or rendering.
    func waitUntilIdle() async {
        if isIdle { return }
        await withCheckedContinuation { idleContinuations.append($0) }
    }

    private var isIdle: Bool { pending.isEmpty && inflight.isEmpty }

    // MARK: - Scheduling

    private func enqueue(_ key: Key) {
        guard !key.size.isEmpty, entries[key] == nil, !inflight.contains(key), !pending.contains(key) else { return }
        pending.append(key)
    }

    private func enqueuePrefetch() {
        for page in prefetchPages {
            for size in registeredSizes {
                enqueue(Key(page: page, size: size))
            }
        }
    }

    /// A job is only worth running while some view still shows (or will soon show) that page at that size.
    /// Waiters on a page that was skipped (arrow key held down) are stale: the views ignore their results.
    private func isWanted(_ key: Key) -> Bool {
        registeredSizes.contains(key.size) && prefetchPages.contains(key.page)
    }

    private func nextJob() -> Key? {
        for key in pending where !isWanted(key) { waiters[key] = nil }
        pending.removeAll { !isWanted($0) }
        let focus = focusPage
        func score(_ key: Key) -> Int {
            (waiters[key] != nil ? 0 : 1000) + abs(key.page - focus) * 10 + (key.page < focus ? 1 : 0)
        }
        guard let best = pending.enumerated().min(by: { score($0.element) < score($1.element) }) else { return nil }
        return pending.remove(at: best.offset)
    }

    private func pump() {
        while !freeRenderers.isEmpty, let key = nextJob() {
            start(key)
        }
        if isIdle, !idleContinuations.isEmpty {
            let continuations = idleContinuations
            idleContinuations = []
            for c in continuations { c.resume() }
        }
    }

    private func start(_ key: Key) {
        let slot = freeRenderers.removeLast()
        let renderer = renderers[slot]
        let started = generation
        inflight.insert(key)
        Task { [weak self] in
            let result = await renderer.render(page: key.page, bounds: key.size)
            self?.finish(key, slot: slot, generation: started, result: result)
        }
    }

    private func finish(_ key: Key, slot: Int, generation started: Int, result: RenderedPage?) {
        guard started == generation else { return }  // rendered from a document that has been replaced
        inflight.remove(key)
        freeRenderers.append(slot)
        if let result {
            tick += 1
            entries[key] = Entry(image: result.image, bytes: result.byteCount, lastUsed: tick)
            totalBytes += result.byteCount
        }
        let callbacks = waiters.removeValue(forKey: key) ?? []
        for waiter in callbacks { waiter.completion(result?.image) }
        evict()
        pump()
    }

    /// Evicts least-recently-used entries (stale sizes first), never those of the focus page.
    private func evict() {
        guard totalBytes > byteLimit else { return }
        let sizes = registeredSizes
        let focus = focusPage
        let victims = entries
            .filter { !($0.key.page == focus && sizes.contains($0.key.size)) }
            .sorted { lhs, rhs in
                let ls = sizes.contains(lhs.key.size), rs = sizes.contains(rhs.key.size)
                if ls != rs { return !ls }
                return lhs.value.lastUsed < rhs.value.lastUsed
            }
        for (key, entry) in victims {
            if totalBytes <= byteLimit { break }
            entries[key] = nil
            totalBytes -= entry.bytes
        }
    }
}
