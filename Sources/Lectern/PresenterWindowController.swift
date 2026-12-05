import AppKit
import LecternCore

/// The speaker's window: current slide, next slide, notes, timer, clock, counter and indicators.
@MainActor
final class PresenterWindowController: PresentationObserver {
    static let defaultSize = NSSize(width: 1280, height: 800)

    let window: NSWindow
    let currentView: SlideView
    let nextView: SlideView
    private unowned let controller: PresentationController

    private let counter = CounterLabel()
    private let timerView = ClockTimerView()
    private let clockLabel = makeLabel("", size: 30, weight: .medium, monospacedDigits: true)
    private let nextCaption = makeLabel("NEXT", size: 13, weight: .semibold, color: Theme.secondary)
    private let notesCaption = makeLabel("NOTES", size: 13, weight: .semibold, color: Theme.secondary)
    private let endLabel = makeLabel("End of presentation", size: 16, weight: .medium, color: Theme.secondary)
    private let blackoutBadge = StatusBadge(text: "BLACKED OUT", background: Theme.warning)
    private let gotoHUD = GotoHUD()
    private let notesScroll: NSScrollView
    private let notesText: NSTextView
    private var lastNote = ""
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
            view.pageBoxProvider = { [unowned deck] in deck.pageBox(at: $0) }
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
        window.contentMinSize = NSSize(width: 900, height: 580)
        window.appearance = NSAppearance(named: .darkAqua)

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.background.cgColor
        window.contentView = root

        configureNotes()
        buildLayout(in: root, deck: deck)

        currentView.onClick = { [unowned controller] page, point in controller.handleClick(pageIndex: page, pointInPage: point) }
        timerView.onStartPause = { [unowned controller] in controller.perform(.toggleTimer) }
        timerView.onReset = { [unowned controller] in controller.perform(.resetTimer) }

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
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

    private func buildLayout(in root: NSView, deck: Deck) {
        let margin: CGFloat = 16
        let stage = NSView()
        let rightColumn = NSView()
        let bar = NSView()
        for view in [stage, rightColumn, bar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        stage.addSubview(currentView)
        currentView.addSubview(blackoutBadge)
        currentView.addSubview(gotoHUD)
        rightColumn.addSubview(nextCaption)
        rightColumn.addSubview(nextView)
        nextView.addSubview(endLabel)
        rightColumn.addSubview(notesCaption)
        rightColumn.addSubview(notesScroll)
        for view in [counter, timerView, clockLabel] {
            bar.addSubview(view)
        }
        blackoutBadge.isHidden = true
        endLabel.translatesAutoresizingMaskIntoConstraints = false
        endLabel.isHidden = true

        let box = deck.pageBox(at: 0)
        let aspect = box.height / max(box.width, 1)

        let widthFill = currentView.widthAnchor.constraint(equalTo: stage.widthAnchor)
        widthFill.priority = .defaultHigh - 1
        let heightFill = currentView.heightAnchor.constraint(equalTo: stage.heightAnchor)
        heightFill.priority = .defaultHigh - 1

        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: margin),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -margin),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            bar.heightAnchor.constraint(equalToConstant: 64),

            stage.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: margin),
            stage.topAnchor.constraint(equalTo: root.topAnchor, constant: margin),
            stage.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            stage.trailingAnchor.constraint(equalTo: rightColumn.leadingAnchor, constant: -margin),

            rightColumn.topAnchor.constraint(equalTo: root.topAnchor, constant: margin),
            rightColumn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -margin),
            rightColumn.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            rightColumn.widthAnchor.constraint(equalTo: root.widthAnchor, multiplier: 0.36),

            currentView.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            currentView.topAnchor.constraint(equalTo: stage.topAnchor),
            currentView.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor),
            currentView.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
            currentView.heightAnchor.constraint(equalTo: currentView.widthAnchor, multiplier: aspect),
            widthFill, heightFill,

            blackoutBadge.topAnchor.constraint(equalTo: currentView.topAnchor, constant: 12),
            blackoutBadge.leadingAnchor.constraint(equalTo: currentView.leadingAnchor, constant: 12),
            gotoHUD.centerXAnchor.constraint(equalTo: currentView.centerXAnchor),
            gotoHUD.bottomAnchor.constraint(equalTo: currentView.bottomAnchor, constant: -16),

            nextCaption.topAnchor.constraint(equalTo: rightColumn.topAnchor),
            nextCaption.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            nextCaption.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
            nextView.topAnchor.constraint(equalTo: nextCaption.bottomAnchor, constant: 6),
            nextView.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            nextView.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
            nextView.heightAnchor.constraint(equalTo: nextView.widthAnchor, multiplier: aspect),
            endLabel.centerXAnchor.constraint(equalTo: nextView.centerXAnchor),
            endLabel.centerYAnchor.constraint(equalTo: nextView.centerYAnchor),
            notesCaption.topAnchor.constraint(equalTo: nextView.bottomAnchor, constant: 14),
            notesCaption.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            notesCaption.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
            notesScroll.topAnchor.constraint(equalTo: notesCaption.bottomAnchor, constant: 6),
            notesScroll.leadingAnchor.constraint(equalTo: rightColumn.leadingAnchor),
            notesScroll.trailingAnchor.constraint(equalTo: rightColumn.trailingAnchor),
            notesScroll.bottomAnchor.constraint(equalTo: rightColumn.bottomAnchor),

            counter.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            counter.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            timerView.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            timerView.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            clockLabel.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            clockLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
    }

    // MARK: - Observer

    func presentationDidChange(_ state: PresentationState, change: PresentationChange) {
        lastState = state
        if change.contains(.page) {
            currentView.setPage(state.current)
            nextView.setPage(state.preview)
            endLabel.isHidden = state.preview != nil
            nextCaption.stringValue = state.nextLabel.map { "NEXT  -  \($0)" } ?? "NEXT"
            counter.set(counter: state.counter, total: state.total)
        }
        if change.contains(.page) || change.contains(.notesFont) {
            setNotes(state.note, size: state.notesFontSize, resetScroll: change.contains(.page))
            notesCaption.stringValue = "NOTES  -  \(Int(state.notesFontSize)) pt"
        }
        if change.contains(.blackout) {
            blackoutBadge.isHidden = !state.blackout
            currentView.blackedOut = state.blackout
        }
        if change.contains(.goto) { gotoHUD.update(buffer: state.gotoBuffer) }
        if change.contains(.timer) { tick() }
    }

    private func setNotes(_ note: String, size: Double, resetScroll: Bool) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = size * 0.18
        style.paragraphSpacing = size * 0.5
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: Theme.text,
            .paragraphStyle: style,
        ]
        notesText.textStorage?.setAttributedString(NSAttributedString(string: note, attributes: attributes))
        lastNote = note
        if resetScroll { notesText.scrollToBeginningOfDocument(nil) }
    }

    private func tick() {
        let now = Date()
        clockLabel.stringValue = clockFormatter.string(from: now)
        guard let state = lastState else { return }
        timerView.update(
            elapsed: controller.timerElapsed(at: now),
            state: state.timerState,
            targetMinutes: state.timerTargetMinutes
        )
    }

    func close() {
        ticker?.invalidate()
        ticker = nil
        currentView.detach()
        nextView.detach()
        window.close()
    }

    // MARK: - QA

    var clockText: String { clockLabel.stringValue }
    var timerText: String { TimerModel.format(controller.timerElapsed()) }
}
