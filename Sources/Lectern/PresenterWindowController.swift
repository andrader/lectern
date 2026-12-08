import AppKit
import LecternCore

/// The speaker's window. Left column: the current slide at the top with the notes under it. Right column: the
/// next slide, then the slide counter, the timer with its estimates and buttons, and the clock.
@MainActor
final class PresenterWindowController: NSObject, PresentationObserver, NSWindowDelegate {
    static let defaultSize = NSSize(width: 1280, height: 800)

    let window: NSWindow
    let currentView: SlideView
    let nextView: SlideView
    private unowned let controller: PresentationController

    private let counter = CounterView()
    private let timerView = ClockTimerView()
    private let nextCaption = makeLabel("NEXT", size: 13, weight: .semibold, color: Theme.secondary)
    private let notesCaption = makeLabel("NOTES", size: 13, weight: .semibold, color: Theme.secondary)
    private let endLabel = makeLabel("End of presentation", size: 16, weight: .medium, color: Theme.secondary)
    private let blackoutBadge = StatusBadge(text: "BLACKED OUT", background: Theme.warning)
    private let gotoHUD = GotoHUD()
    private let notesScroll: NSScrollView
    private let notesText: NSTextView
    private var currentAspect: NSLayoutConstraint!
    private var nextAspect: NSLayoutConstraint!
    private var lastNote = ""
    private var lastShownPage: Int?
    private var lastState: PresentationState?
    private var ticker: Timer?
    private let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init(controller: PresentationController) {
        self.controller = controller
        let deck = controller.deck
        currentView = SlideView(cache: controller.cache)
        nextView = SlideView(cache: controller.cache)
        for view in [currentView, nextView] {
            // Through the controller, not the deck: the deck is replaced when the files change on disk.
            view.pageGeometryProvider = { [unowned controller] in controller.deck.pageGeometry(at: $0) }
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        notesScroll = NSTextView.scrollableTextView()
        guard let text = notesScroll.documentView as? NSTextView else { fatalError("scrollableTextView without text view") }
        notesText = text

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Lectern - \(deck.title) (presenter)"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 900, height: 560)
        window.appearance = NSAppearance(named: .darkAqua)
        super.init()
        window.delegate = self

        let root = PresenterRootView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.background.cgColor
        window.contentView = root

        configureNotes()
        buildLayout(in: root, deck: deck)

        currentView.onClick = { [unowned controller] page, point in controller.handleClick(pageIndex: page, pointInPage: point) }
        currentView.onSecondaryClick = { [unowned controller] in controller.handleSecondaryClick() }
        currentView.onScrollStep = { [unowned controller] in controller.handleScrollStep($0) }
        counter.onCommit = { [unowned controller] in controller.gotoPage($0) }
        timerView.onStartPause = {[unowned controller] in controller.perform(.toggleTimer) }
        timerView.onReset = { [unowned controller] in controller.perform(.resetTimer) }

        // 4 Hz so the displayed seconds never lag the real ones by up to a second.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
                self?.controller.timingsTick()  // periodic CSV write (every 15 s while the timer runs)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        tick()
    }

    // MARK: - Layout

    private func configureNotes() {
        notesText.isEditable = false
        notesText.isSelectable = true
        notesText.isRichText = false
        notesText.drawsBackground = true
        notesText.backgroundColor = Theme.panel
        notesText.textColor = Theme.text
        notesText.textContainerInset = NSSize(width: 12, height: 10)
        notesScroll.drawsBackground = true
        notesScroll.backgroundColor = Theme.panel
        notesScroll.hasVerticalScroller = true
        notesScroll.autohidesScrollers = true
        notesScroll.borderType = .noBorder
        notesScroll.wantsLayer = true
        notesScroll.layer?.cornerRadius = 8
        notesScroll.translatesAutoresizingMaskIntoConstraints = false
    }

    /// Height/width of the first page: the slide views keep this aspect.
    private static func aspect(of deck: Deck) -> CGFloat {
        let size = deck.pageGeometry(at: 0).displaySize
        return size.height / max(size.width, 1)
    }

    /// A reloaded deck may have another page shape: the views' aspect constraints follow it.
    private func updateAspect(for deck: Deck) {
        let aspect = Self.aspect(of: deck)
        guard abs(aspect - currentAspect.multiplier) > 0.0001 else { return }
        NSLayoutConstraint.deactivate([currentAspect, nextAspect])
        currentAspect = currentView.heightAnchor.constraint(equalTo: currentView.widthAnchor, multiplier: aspect)
        nextAspect = nextView.heightAnchor.constraint(equalTo: nextView.widthAnchor, multiplier: aspect)
        NSLayoutConstraint.activate([currentAspect, nextAspect])
    }

    private func buildLayout(in root: NSView, deck: Deck) {
        let margin: CGFloat = 16
        let leftColumn = NSView()
        let rightColumn = NSView()
        for view in [leftColumn, rightColumn] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        leftColumn.addSubview(currentView)
        currentView.addSubview(blackoutBadge)
        currentView.addSubview(gotoHUD)
        leftColumn.addSubview(notesCaption)
        leftColumn.addSubview(notesScroll)
        rightColumn.addSubview(nextCaption)
        rightColumn.addSubview(nextView)
        nextView.addSubview(endLabel)
        rightColumn.addSubview(counter)
        rightColumn.addSubview(timerView)
        blackoutBadge.isHidden = true
        endLabel.translatesAutoresizingMaskIntoConstraints = false
        endLabel.isHidden = true

        let aspect = Self.aspect(of: deck)
        currentAspect = currentView.heightAnchor.constraint(equalTo: currentView.widthAnchor, multiplier: aspect)
        nextAspect = nextView.heightAnchor.constraint(equalTo: nextView.widthAnchor, multiplier: aspect)

        // "Fill" preferences stay below the window's size-stay-put priority (500): above it, Auto Layout
        // resizes the window to make them satisfiable instead of fitting the slides into the window.
        let fillPriority = NSLayoutConstraint.Priority(400)
        // The current slide fills its column's width, as far as the notes' minimum height allows: a slide
        // taller than that shrinks (and sits in the middle of the column).
        let widthFill = currentView.widthAnchor.constraint(equalTo: leftColumn.widthAnchor)
        widthFill.priority = fillPriority
        let notesMinHeight = notesScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)
        notesMinHeight.priority = NSLayoutConstraint.Priority(999)
        // The next slide fits its column by aspect: width fills the column unless the height cap bites.
        let nextWidthFill = nextView.widthAnchor.constraint(equalTo: rightColumn.widthAnchor)
        nextWidthFill.priority = fillPriority

        NSLayoutConstraint.activate([
            leftColumn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: margin),
            leftColumn.topAnchor.constraint(equalTo: root.topAnchor, constant: margin),
            leftColumn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -margin),
            leftColumn.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor, constant: -margin),

            rightColumn.topAnchor.constraint(equalTo: leftColumn.topAnchor),
            rightColumn.bottomAnchor.constraint(equalTo: leftColumn.bottomAnchor),
            rightColumn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -margin),
            rightColumn.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.30),

            // Left column: the current slide at the top, the notes under it.
            currentView.topAnchor.constraint(equalTo: leftColumn.topAnchor),
            currentView.centerXAnchor.constraint(equalTo: leftColumn.centerXAnchor),
            currentView.widthAnchor.constraint(lessThanOrEqualTo: leftColumn.widthAnchor),
            currentAspect,
            widthFill, notesMinHeight,

            blackoutBadge.topAnchor.constraint(equalTo: currentView.topAnchor, constant: 12),
            blackoutBadge.leadingAnchor.constraint(equalTo: currentView.leadingAnchor, constant: 12),
            gotoHUD.centerXAnchor.constraint(equalTo: currentView.centerXAnchor),
            gotoHUD.bottomAnchor.constraint(equalTo: currentView.bottomAnchor, constant: -16),

            notesCaption.topAnchor.constraint(equalTo: currentView.bottomAnchor, constant: 12),
            notesCaption.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            notesCaption.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            notesScroll.topAnchor.constraint(equalTo: notesCaption.bottomAnchor, constant: 6),
            notesScroll.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            notesScroll.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            notesScroll.bottomAnchor.constraint(equalTo: leftColumn.bottomAnchor),

            // Right column: the next slide, then the counter and the timer block (which ends with the clock).
            nextCaption.topAnchor.constraint(equalTo: rightColumn.topAnchor),
            nextCaption.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            nextCaption.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
            nextView.topAnchor.constraint(equalTo: nextCaption.bottomAnchor, constant: 6),
            nextView.centerXAnchor.constraint(equalTo: rightColumn.centerXAnchor),
            nextView.widthAnchor.constraint(lessThanOrEqualTo: rightColumn.widthAnchor),
            nextView.heightAnchor.constraint(lessThanOrEqualTo: rightColumn.heightAnchor, multiplier: 0.4),
            nextAspect, nextWidthFill,
            endLabel.centerXAnchor.constraint(equalTo: nextView.centerXAnchor),
            endLabel.centerYAnchor.constraint(equalTo: nextView.centerYAnchor),

            counter.topAnchor.constraint(equalTo: nextView.bottomAnchor, constant: 14),
            counter.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            counter.trailingAnchor.constraint(lessThanOrEqualTo: rightColumn.trailingAnchor),
            timerView.topAnchor.constraint(equalTo: counter.bottomAnchor, constant: 10),
            timerView.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            timerView.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
        ])
    }

    // MARK: - Observer

    func presentationDidChange(_ state: PresentationState, change: PresentationChange) {
        lastState = state
        if change.contains(.deck) { updateAspect(for: controller.deck) }
        if change.contains(.page) {
            currentView.setPage(state.current)
            nextView.setPage(state.preview)
            endLabel.isHidden = state.preview != nil
            nextCaption.stringValue = state.nextLabel.map { "NEXT  -  \($0)" } ?? "NEXT"
            counter.set(counter: state.counter, total: state.total)
        }
        if change.contains(.page) || change.contains(.notesFont) {
            setNotes(state.note, size: state.notesFontSize, resetScroll: change.contains(.page) && !(change.contains(.deck) && state.current == lastShownPage))
            lastShownPage = state.current
            notesCaption.stringValue = "NOTES  -  \(Int(state.notesFontSize)) pt"
        }
        if change.contains(.blackout) {
            // Only the audience goes black; the speaker keeps seeing the slide, dimmed, with the badge.
            blackoutBadge.isHidden = !state.blackout
            currentView.dimmed = state.blackout
        }
        if change.contains(.goto) { gotoHUD.update(buffer: state.gotoBuffer) }
        // The slide time follows the page too, so it never shows the previous slide's value (also while paused).
        if change.contains(.timer) || change.contains(.page) { tick() }
    }

    private func setNotes(_ note: String, size: Double, resetScroll: Bool) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = size * 0.18
        style.paragraphSpacing = size  // about one line between paragraphs
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: Theme.text,
            .paragraphStyle: style,
        ]
        // A run of blank lines is one paragraph break (its gap is `paragraphSpacing`); a single newline is a
        // plain line break (U+2028), not another paragraph.
        let display = note
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n([ \t]*\n)+"#, with: "\u{1}", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: "\u{2028}")
            .replacingOccurrences(of: "\u{1}", with: "\n")
        notesText.textStorage?.setAttributedString(NSAttributedString(string: display, attributes: attributes))
        lastNote = note
        if resetScroll { notesText.scrollToBeginningOfDocument(nil) }
    }

    private func tick() {
        let now = Date()
        timerView.clockText = clockFormatter.string(from: now)
        guard let state = lastState else { return }
        timerView.update(
            elapsed: controller.timerElapsed(at: now),
            slideElapsed: controller.currentSlideSeconds(at: now),
            state: state.timerState,
            targetMinutes: state.timerTargetMinutes,
            speech: controller.speechReadout(at: now)
        )
    }

    /// Losing focus abandons a half-typed counter.
    func windowDidResignKey(_ notification: Notification) {
        counter.cancelEditing()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)  // closing either window is a quit request (confirmed while presenting)
        return false
    }

    func close() {
        ticker?.invalidate()
        ticker = nil
        currentView.detach()
        nextView.detach()
        window.delegate = nil
        window.close()
    }

    // MARK: - QA

    var notesTextView: NSTextView { notesText }
    var notesScrollOffset: CGFloat { notesScroll.contentView.bounds.origin.y }
    /// The counter field's text and whether it is being edited.
    var counterFieldText: String { counter.fieldText }
    var isEditingCounter: Bool { counter.isEditing }
    /// Focuses the counter field as a click on it does.
    func beginEditingCounter() {
        window.makeKeyAndOrderFront(nil)
        counter.beginEditing()
    }
    var counterView: NSView { counter }
    var clockText: String { timerView.clockText }
    var timerText: String { TimerModel.format(controller.timerElapsed()) }
    var slideTimeText: String { timerView.slideText }
    var estimateTexts: [String] { [timerView.slideText, timerView.totalText, timerView.endText] }
}
