import AVFoundation
import AppKit
import LecternCore

/// Video playback, implemented by `VideoOverlayController` (`PresentationController.videoController`).
///
/// - `toggle()`: start/stop the video of the current page (`v` key); no-op when the page has none.
/// - `stop()`: stop and hide any video; called on every page change.
/// - `handleClick(pageIndex:pointInPage:)`: a click on the slide in either window (absolute page space);
///   return true when it was consumed (e.g. it hit a video link rect).
/// - `remoteState` and the play/pause/resume methods: the shutter remote's video controls (see `RemoteAction`;
///   the remote's "stop" is `stop()`). Playing and resuming make no sound while blacked out.
/// - `qaState`: merged into the QA state JSON under `"video"`.
@MainActor
protocol VideoControlling: AnyObject {
    func toggle()
    func stop()
    func handleClick(pageIndex: Int, pointInPage: CGPoint) -> Bool
    var remoteState: RemoteVideoState { get }
    func playVideo()
    func pauseVideo()
    func resumeVideo()
    var qaState: [String: Any] { get }

    /// QA only: when set before playback starts, the controller keeps a way to read the current video frame
    /// (`cacheDisplay` and `screencapture` cannot see `AVPlayerLayer` pixels).
    var qaCaptureEnabled: Bool { get set }
    /// QA only: the frame currently shown by the video layers, nil when no video is active.
    func qaVideoFrame() async -> CGImage?
    /// QA only: the video layer's frame in `view` coordinates (bottom-left origin), nil when it is not shown there.
    func qaVideoRect(in view: SlideView) -> CGRect?
}

struct PresentationChange: OptionSet, Sendable {
    let rawValue: Int
    static let page = PresentationChange(rawValue: 1 << 0)
    static let blackout = PresentationChange(rawValue: 1 << 1)
    static let timer = PresentationChange(rawValue: 1 << 2)
    static let notesFont = PresentationChange(rawValue: 1 << 3)
    static let goto = PresentationChange(rawValue: 1 << 4)
    /// The deck was replaced (reload): page geometry, counts and notes may all differ.
    static let deck = PresentationChange(rawValue: 1 << 5)
    static let all: PresentationChange = [.page, .blackout, .timer, .notesFont, .goto]
}

struct PresentationState: Equatable {
    var current: Int
    var preview: Int?
    var total: Int
    var label: String
    var counter: String
    var nextLabel: String?
    var note: String
    var blackout: Bool
    var timerState: TimerModel.State
    var timerTargetMinutes: Double?
    var notesFontSize: Double
    var gotoBuffer: String?
}

@MainActor
protocol PresentationObserver: AnyObject {
    func presentationDidChange(_ state: PresentationState, change: PresentationChange)
}

@MainActor
final class PresentationController {
    static let minNotesFontSize = 8.0
    static let maxNotesFontSize = 48.0
    static let defaultNotesFontSize = 18.0
    static let notesFontStep = 2.0
    static let navigationThrottle: TimeInterval = 0.030

    /// The deck on screen; replaced in place by `replaceDeck` when the files change on disk.
    private(set) var deck: Deck
    /// How many times the deck was replaced by a reload.
    private(set) var reloadCount = 0
    let windowed: Bool
    let cache: RenderCache
    private(set) var navigator: Navigator
    private(set) var timer = TimerModel()
    /// Per-slide and per-page time, counted only while `timer` runs (always accumulated; written only when enabled).
    private(set) var timings = SlideTimingAccumulator()
    private(set) var blackout = false
    private(set) var notesFontSize: Double
    private let estimator: SpeechEstimator
    /// Speaking-time estimates of the deck on screen (recomputed on reload and when a video duration arrives).
    private(set) var speech: DeckSpeech
    /// Durations of the linked videos read so far, by file (read again after a reload).
    private var videoDurations: [URL: TimeInterval] = [:]
    private var videoDurationsRequested: Set<URL> = []
    private var mapper = KeyMapper()
    private var lastNavigationUptime: TimeInterval = 0
    private var switchStart: ContinuousClock.Instant?
    private(set) var lastSwitchMs: Double?
    private var observers: [WeakObserver] = []

    private(set) var audience: AudienceWindowController!
    private(set) var presenter: PresenterWindowController!
    private(set) var screens: ScreenManager!

    private(set) var videoController: VideoControlling?

    private struct WeakObserver {
        weak var value: (any PresentationObserver)?
    }

    init(deck: Deck, windowed: Bool, startPage: Int?, estimator: SpeechEstimator = .default) {
        self.deck = deck
        self.windowed = windowed
        self.estimator = estimator
        speech = Self.makeSpeech(deck: deck, estimator: estimator, durations: [:])
        cache = RenderCache(data: deck.data)
        var nav = Navigator(map: deck.overlayMap)
        if let startPage {
            if startPage < 1 || startPage > deck.pageCount {
                let clamped = min(max(startPage, 1), deck.pageCount)
                let message = "--page \(startPage) is outside 1...\(deck.pageCount); starting at page \(clamped)"
                Log.app.warning("\(message)")
                printStderr("lectern: warning: \(message)")
            }
            nav.go(to: startPage - 1)
        }
        navigator = nav
        timings.pageChanged(to: nav.current, slideStart: deck.overlayMap.logicalSlideStart(of: nav.current), at: Date())
        timingsLog = TimingsLogSession(pdf: deck.url)
        let configured = deck.pdfpc?.noteFontSize ?? Self.defaultNotesFontSize
        notesFontSize = min(Self.maxNotesFontSize, max(Self.minNotesFontSize, configured.rounded()))
    }

    // MARK: - Lifecycle

    func start() {
        loadVideoDurations()
        audience = AudienceWindowController(controller: self)
        presenter = PresenterWindowController(controller: self)
        screens = ScreenManager(controller: self, audience: audience, presenter: presenter, windowed: windowed)
        addObserver(audience)
        addObserver(presenter)
        videoController = VideoOverlayController(controller: self)
        updatePrefetch()
        screens.apply(initial: true)
        audience.window.orderFront(nil)
        presenter.window.makeKeyAndOrderFront(nil)
        notify(.all)
    }

    func shutdown() {
        videoController?.stop()
        screens?.invalidate()
        audience?.close()
        presenter?.close()
    }

    func owns(window: NSWindow) -> Bool {
        window === audience?.window || window === presenter?.window
    }

    // MARK: - Observers

    func addObserver(_ observer: any PresentationObserver) {
        observers.removeAll { $0.value == nil }
        observers.append(WeakObserver(value: observer))
    }

    func state() -> PresentationState {
        let current = navigator.current
        let preview = navigator.preview
        return PresentationState(
            current: current,
            preview: preview,
            total: deck.pageCount,
            label: deck.labels.label(at: current),
            counter: deck.labels.counterLabel(at: current),
            nextLabel: preview.map { deck.labels.label(at: $0) },
            note: deck.notes.note(forPage: current),
            blackout: blackout,
            timerState: timer.state,
            timerTargetMinutes: deck.pdfpc?.duration,
            notesFontSize: notesFontSize,
            gotoBuffer: mapper.gotoBuffer
        )
    }

    private func notify(_ change: PresentationChange) {
        let snapshot = state()
        observers.removeAll { $0.value == nil }
        for observer in observers { observer.value?.presentationDidChange(snapshot, change: change) }
    }

    func timerElapsed(at now: Date = Date()) -> TimeInterval { timer.elapsed(at: now) }

    // MARK: - Speaking-time estimates

    private static func makeSpeech(deck: Deck, estimator: SpeechEstimator, durations: [URL: TimeInterval]) -> DeckSpeech {
        let links = deck.videoLinks.mapValues { $0.map(\.url) }
        return DeckSpeech.make(
            note: { deck.notes.note(forPage: $0) },
            map: deck.overlayMap,
            estimator: estimator,
            videoSeconds: DeckSpeech.videoSeconds(linksByPage: links, durations: durations, map: deck.overlayMap)
        )
    }

    /// Reads the duration of each linked video that exists, off the main actor; the estimates are recomputed as
    /// each one arrives. A video that cannot be read counts for nothing.
    private func loadVideoDurations() {
        let urls = Set(deck.videoLinks.values.flatMap { $0 }.filter(\.exists).map(\.url))
        for url in urls where !videoDurationsRequested.contains(url) {
            videoDurationsRequested.insert(url)
            Task { [weak self] in
                let seconds = try? await AVURLAsset(url: url).load(.duration).seconds
                guard let self, let seconds, seconds.isFinite, seconds > 0 else { return }
                self.videoDurations[url] = seconds
                self.speech = Self.makeSpeech(deck: self.deck, estimator: self.estimator, durations: self.videoDurations)
            }
        }
    }

    /// The estimate labels for the slide on screen.
    func speechReadout(at now: Date = Date()) -> SpeechReadout {
        speech.readout(
            elapsed: timerElapsed(at: now),
            slideStart: navigator.map.logicalSlideStart(of: navigator.current),
            slideElapsed: currentSlideSeconds(at: now)
        )
    }

    func currentSlideSeconds(at now: Date = Date()) -> TimeInterval { timings.currentSlideSeconds(at: now) }

    /// The rows of the timings CSV for what has been recorded so far.
    func timingRows(at now: Date = Date()) -> [SlideTimingsCSV.Row] {
        SlideTimingsCSV.rows(from: timings, at: now, map: deck.overlayMap, labels: deck.labels)
    }

    /// Whether the timings CSV is being recorded (`--timings` or the menu toggle); set by `AppDelegate`.
    var recordingEnabled: () -> Bool = { false }
    private var timingsLog: TimingsLogSession

    /// Writes the CSV as we go (see `TimingsLogSession`). Failures are logged once per session, never thrown, and
    /// never block anything. `final` marks the last write of a session (quit, replacement, reset): it always prints
    /// the path; other writes only print the first one.
    private func recordTimings(_ trigger: TimingsLogSession.Trigger = .event, final: Bool = false, at now: Date = Date()) {
        let outcome = timingsLog.update(rows: timingRows(at: now), enabled: recordingEnabled(), trigger: trigger, now: now)
        switch outcome {
        case .skipped:
            break
        case .wrote(let url, let isFirst):
            Log.app.info("wrote timings \(url.path)")
            if isFirst || final { printStderr("LECTERN: wrote timings \(url.path)") }
        case .unchanged(let url):
            if final { printStderr("LECTERN: wrote timings \(url.path)") }
        case .failed(let message, let shouldLog):
            if shouldLog {
                Log.app.error("could not write timings next to \(self.deck.url.path): \(message)")
                printStderr("lectern: could not write timings next to \(deck.url.path): \(message)")
            }
        }
    }

    /// Final write before quitting or replacing the deck.
    func finishTimings(at now: Date = Date()) { recordTimings(final: true, at: now) }

    /// Called by the presenter ticker: a periodic write (every 15 s) while the timer runs.
    func timingsTick(at now: Date = Date()) {
        if timer.state == .running { recordTimings(.periodic, at: now) }
    }

    // MARK: - Presenting state

    /// True when the audience is shown full screen or the timer is running (quit asks for confirmation).
    var isPresenting: Bool {
        (audience?.isFullscreen ?? false) || timer.state == .running
    }

    // MARK: - Input

    private static func isNavigation(_ command: KeyCommand) -> Bool {
        switch command {
        case .next, .previous, .nextLogical, .previousLogical: true
        default: false
        }
    }

    private static func allowsRepeat(_ input: KeyInput) -> Bool {
        switch input.keyCode {
        case KeyCode.leftArrow, KeyCode.rightArrow, KeyCode.upArrow, KeyCode.downArrow,
            KeyCode.pageUp, KeyCode.pageDown, KeyCode.space, KeyCode.equals, KeyCode.minus,
            KeyCode.keypadPlus, KeyCode.keypadMinus:
            return true
        default:
            return false
        }
    }

    /// Feeds a key through `KeyMapper` and performs the resulting command. Returns true when the key was
    /// consumed (so the event must not reach the responder chain or menus).
    ///
    /// `hardware` is true for real key events: repeats of non-navigation keys are ignored and navigation
    /// is throttled to one command per 30 ms. QA-injected keys use the same path with `hardware == false`.
    @discardableResult
    func handleKey(_ input: KeyInput, isRepeat: Bool = false, hardware: Bool = false) -> Bool {
        if input.command || input.control || input.option { return false }
        if hardware, isRepeat, !Self.allowsRepeat(input) { return true }
        let before = mapper.gotoBuffer
        let command = mapper.handle(input)
        let after = mapper.gotoBuffer
        if before != after { notify(.goto) }
        if hardware, Self.isNavigation(command), !navigationAllowed() { return true }
        if command != .none { perform(command) }
        return command != .none || before != nil || after != nil
    }

    /// The throttle shared by every hardware navigation input (keys, clicks, the wheel): one step per 30 ms,
    /// so a bouncing clicker or a spinning wheel cannot skip pages.
    private func navigationAllowed() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastNavigationUptime < Self.navigationThrottle { return false }
        lastNavigationUptime = now
        return true
    }

    func perform(_ command: KeyCommand) {
        switch command {
        case .next: didNavigate(navigator.next())
        case .previous: didNavigate(navigator.previous())
        case .nextLogical: didNavigate(navigator.nextLogical())
        case .previousLogical: didNavigate(navigator.previousLogical())
        case .first: didNavigate(navigator.first())
        case .last: didNavigate(navigator.last())
        case .gotoPage(let text): gotoPage(text)
        case .swapScreens: screens.swap()
        case .toggleBlackout:
            blackout.toggle()
            notify(.blackout)
        case .toggleFullscreen:
            screens.toggleFullscreen()
        case .toggleTimer:
            let now = Date()
            timer.toggle(at: now)
            if timer.state == .running {
                timings.start(at: now)
            } else {
                timings.pause(at: now)
                recordTimings(at: now)
            }
            notify(.timer)
        case .resetTimer:
            let now = Date()
            recordTimings(final: true, at: now)  // the old session ends; the next recorded time starts a new file
            timingsLog.endSession()
            timer.reset()
            timings.reset()
            notify(.timer)
        case .notesLarger: changeNotesFont(by: Self.notesFontStep)
        case .notesSmaller: changeNotesFont(by: -Self.notesFontStep)
        case .toggleVideo: videoController?.toggle()
        case .quit:
            // Deferred: `terminate` may run a nested loop (confirmation) and must not block the caller,
            // e.g. the QA harness that has to answer the confirmation.
            DispatchQueue.main.async { NSApp.terminate(nil) }
        case .none: break
        }
    }

    /// 1-based go-to by physical page number (QA `page:N`).
    func go(toPageNumber number: Int) {
        didNavigate(navigator.go(to: number - 1))
    }

    /// Committed `g` buffer or counter text (see `GotoResolver`); an unknown target beeps. Returns whether it
    /// named a page.
    @discardableResult
    func gotoPage(_ text: String) -> Bool {
        guard let target = GotoResolver.target(for: text, labels: deck.labels, current: navigator.current) else {
            NSSound.beep()
            return false
        }
        didNavigate(navigator.go(to: target))
        return true
    }

    private func changeNotesFont(by delta: Double) {
        let size = min(Self.maxNotesFontSize, max(Self.minNotesFontSize, notesFontSize + delta))
        guard size != notesFontSize else { return }
        notesFontSize = size
        notify(.notesFont)
    }

    /// A left click on the current slide of either window; `pointInPage` is nil outside the page (the
    /// letterbox). A video link plays, an internal link (e.g. the backup index) jumps like a keyboard go-to,
    /// anything else goes to the next page. Only the page being shown is clickable, so a click raced by a
    /// page change cannot act on a stale page.
    func handleClick(pageIndex: Int, pointInPage: CGPoint?) {
        guard pageIndex == navigator.current else { return }
        if let point = pointInPage {
            if videoController?.handleClick(pageIndex: pageIndex, pointInPage: point) == true { return }
            if let target = deck.internalLinkTarget(at: pageIndex, point: point) {
                didNavigate(navigator.go(to: target))
                return
            }
        }
        guard navigationAllowed() else { return }
        didNavigate(navigator.next())
    }

    /// A right click (or control-click) on the current slide: the previous page.
    func handleSecondaryClick() {
        guard navigationAllowed() else { return }
        didNavigate(navigator.previous())
    }

    /// A page step from the mouse wheel or a trackpad gesture over the current slide (see `ScrollStepper`).
    func handleScrollStep(_ step: ScrollStep) {
        guard navigationAllowed() else { return }
        didNavigate(step == .next ? navigator.next() : navigator.previous())
    }

    // MARK: - Reload

    /// Swaps in a freshly loaded deck (the PDF or its pdfpc file changed on disk) without touching windows,
    /// blackout, notes size or the timer. The physical page is kept (clamped to the new last page, moved to the
    /// nearest visible one), a playing video stops, the render cache starts over. Slide timings continue when
    /// the page count is unchanged; otherwise the session is finished (final write) and a new one starts at
    /// the current page with the timer state carried over.
    func replaceDeck(_ new: Deck, at now: Date = Date()) {
        let plan = ReloadPolicy.timings(oldPageCount: deck.pageCount, newPageCount: new.pageCount)
        if plan == .restart {
            recordTimings(final: true, at: now)  // still the old deck's rows and labels
            timingsLog.endSession()
            timings = SlideTimingAccumulator()
        }
        videoController?.stop()
        let page = ReloadPolicy.pageIndex(previous: navigator.current, map: new.overlayMap)
        deck = new
        // A video file may have been replaced too: read the durations again.
        videoDurations = [:]
        videoDurationsRequested = []
        speech = Self.makeSpeech(deck: new, estimator: estimator, durations: [:])
        loadVideoDurations()
        navigator = Navigator(map: new.overlayMap, start: page)
        cache.replaceDocument(data: new.data)
        timings.pageChanged(to: page, slideStart: new.overlayMap.logicalSlideStart(of: page), at: now)
        if plan == .restart, timer.state == .running { timings.start(at: now) }
        reloadCount += 1
        switchStart = .now
        lastSwitchMs = nil
        updatePrefetch()
        notify([.deck, .page])
        if plan == .keep, timer.state == .running { recordTimings(at: now) }
    }

    // MARK: - Page changes

    private func didNavigate(_ moved: Bool) {
        guard moved else { return }
        let page = navigator.current
        let now = Date()
        timings.pageChanged(to: page, slideStart: deck.overlayMap.logicalSlideStart(of: page), at: now)
        if timer.state == .running { recordTimings(at: now) }
        switchStart = .now
        lastSwitchMs = nil
        videoController?.stop()
        updatePrefetch()
        notify(.page)
    }

    private func updatePrefetch() {
        let current = navigator.current
        var pages = [current]
        if let next = navigator.preview {
            pages.append(next)
            if let after = navigator.map.nextVisible(after: next) { pages.append(after) }
        }
        if let previous = navigator.map.previousVisible(before: current) { pages.append(previous) }
        cache.setPrefetchPages(pages)
    }

    /// Called by the audience view whenever an image became visible.
    func audienceDidDisplay(page: Int) {
        guard page == navigator.current, let start = switchStart else { return }
        let elapsed = ContinuousClock.now - start
        lastSwitchMs = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        switchStart = nil
    }

    /// Forces both slide views to render at their current size and waits for all renders (QA).
    func settleRendering() async {
        audience?.slideView.refreshNow()
        presenter?.currentView.refreshNow()
        presenter?.nextView.refreshNow()
        await cache.waitUntilIdle()
    }

    // MARK: - QA

    var qaState: [String: Any] {
        let s = state()
        let stats = cache.stats
        var result: [String: Any] = [
            "page": s.current,
            "pageNumber": s.current + 1,
            "label": s.label,
            "counter": s.counter,
            "counterText": "\(s.counter) / \(s.total)",
            "total": s.total,
            "pageCount": deck.pageCount,
            "reloadCount": reloadCount,
            "note": s.note,
            "blackout": s.blackout,
            "timerState": "\(s.timerState)",
            "timerElapsed": timerElapsed(),
            "notesFontSize": s.notesFontSize,
            "gotoBuffer": s.gotoBuffer.map { $0 as Any } ?? NSNull(),
            "cache": [
                "hits": stats.hits, "misses": stats.misses, "bytes": stats.bytes,
                "count": stats.count, "inflight": stats.inflight, "pending": stats.pending,
            ],
            "video": videoController?.qaState ?? ["active": false],
        ]
        let now = Date()
        result["slideTimings"] = [
            "currentSlideSeconds": currentSlideSeconds(at: now),
            "currentSlideText": TimerModel.format(currentSlideSeconds(at: now)),
            "rows": timingRows(at: now).map { row -> [String: Any] in
                ["label": row.label, "firstPage": row.firstPage, "pages": row.pages,
                 "seconds": row.seconds, "visits": row.visits]
            },
            "pageSeconds": Dictionary(uniqueKeysWithValues: timings.pageSeconds(at: now).map { (String($0.key + 1), $0.value) }),
        ] as [String: Any]
        let readout = speechReadout(at: now)
        result["speech"] = [
            "slideSeconds": readout.slide.seconds, "slideText": readout.slideText,
            "totalSeconds": readout.total.seconds, "totalLow": readout.total.low, "totalHigh": readout.total.high,
            "totalText": readout.totalText, "projectedEnd": readout.projectedEnd, "endText": readout.endText,
            "wordsPerMinute": estimator.wordsPerMinute, "margin": estimator.margin,
            "slides": speech.order.map { start -> [String: Any] in
                let e = speech.slides[start]!
                return ["firstPage": start + 1, "seconds": e.seconds, "low": e.low, "high": e.high]
            },
        ] as [String: Any]
        result["preview"] = s.preview.map { $0 as Any } ?? NSNull()
        result["lastSwitchMs"] = lastSwitchMs.map { $0 as Any } ?? NSNull()
        result["presenterDimmed"] = presenter?.currentView.dimmed ?? false
        result["presenterSlideVisible"] = !(presenter?.currentView.blackedOut ?? true)
        result["audienceShowsExactImage"] = audience?.slideView.showsExactImage ?? false
        result["presenterShowsExactImage"] = presenter?.currentView.showsExactImage ?? false
        return result
    }
}
