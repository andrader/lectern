import AppKit
import LecternCore

enum Theme {
    static let background = NSColor(calibratedWhite: 0.10, alpha: 1)
    static let panel = NSColor(calibratedWhite: 0.15, alpha: 1)
    static let text = NSColor(calibratedWhite: 0.94, alpha: 1)
    static let secondary = NSColor(calibratedWhite: 0.62, alpha: 1)
    static let running = NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.5, alpha: 1)
    static let warning = NSColor(calibratedRed: 0.92, green: 0.25, blue: 0.22, alpha: 1)
    static let accent = NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 1)
}

@MainActor
func makeLabel(
    _ text: String = "",
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = Theme.text,
    monospacedDigits: Bool = false
) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = monospacedDigits
        ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
        : .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

/// Button that never takes keyboard focus, so Space/arrows keep driving the slides. Pressing it ends any text
/// editing in the window (the counter field), which a click on a view that refuses focus does not do by itself.
final class NoFocusButton: NSButton {
    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        super.mouseDown(with: event)
    }
}

/// The window's background: a click on it ends any text editing.
final class PresenterRootView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        super.mouseDown(with: event)
    }
}

/// Small rounded pill with text (blackout indicator, go-to HUD).
@MainActor
final class StatusBadge: NSView {
    private let label: NSTextField

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    init(text: String, background: NSColor, foreground: NSColor = .white, size: CGFloat = 16, monospaced: Bool = false) {
        label = makeLabel(text, size: size, weight: .bold, color: foreground, monospacedDigits: monospaced)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = background.cgColor
        layer?.cornerRadius = 8
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// "Go to: 52_" overlay shown while the `g` buffer is open.
@MainActor
final class GotoHUD: NSView {
    private let badge = StatusBadge(
        text: "", background: NSColor(calibratedWhite: 0, alpha: 0.82), size: 26, monospaced: true
    )

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor),
            badge.topAnchor.constraint(equalTo: topAnchor),
            badge.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(buffer: String?) {
        isHidden = buffer == nil
        if let buffer { badge.text = "Go to: \(buffer)_" }
    }
}

/// The current-page field of the counter. Clicking it starts editing with the whole text selected.
final class CounterTextField: NSTextField {
    /// Called with true when editing starts (the field takes focus).
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if currentEditor() == nil {
            // First click: start editing and select everything, so typing replaces the number.
            window?.makeFirstResponder(self)
            currentEditor()?.selectAll(nil)
        } else {
            super.mouseDown(with: event)
        }
    }
}

/// "52 (p 53) / 100", where the current page is an editable field: click it, type a page label or number,
/// Return jumps there (the `g` go-to matching), Esc or losing focus restores the display.
@MainActor
final class CounterView: NSView, NSTextFieldDelegate {
    private let box = NSView()
    private lazy var boxWidth: NSLayoutConstraint = {
        let width = box.widthAnchor.constraint(equalToConstant: 64)
        width.priority = NSLayoutConstraint.Priority(750)  // yields when the column is too narrow
        return width
    }()
    private let field = CounterTextField(string: "")
    private let total = makeLabel("", size: 22, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    /// What the field shows when not editing; kept current even while it is being edited.
    private(set) var displayText = ""
    /// Jump to the typed text; returns false when it names no page (the controller beeps).
    var onCommit: ((String) -> Bool)?

    var isEditing: Bool { field.currentEditor() != nil }
    var fieldText: String { field.stringValue }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        box.translatesAutoresizingMaskIntoConstraints = false
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.panel.cgColor
        box.layer?.cornerRadius = 8
        setHighlighted(false)

        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        field.textColor = Theme.text
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        field.toolTip = "Click, type a page label or number and press Return to jump; Esc cancels"
        field.onFocus = { [weak self] in self?.setHighlighted(true) }
        // When space is short the field truncates, never the "/ N" part.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The box hugs the text instead of stretching across the column.
        field.setContentHuggingPriority(.required, for: .horizontal)
        box.setContentHuggingPriority(.required, for: .horizontal)
        total.setContentHuggingPriority(.required, for: .horizontal)
        total.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(260), for: .horizontal)

        addSubview(box)
        box.addSubview(field)
        addSubview(total)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),
            boxWidth,
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: box.topAnchor, constant: 3),
            field.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -3),
            total.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 8),
            total.lastBaselineAnchor.constraint(equalTo: field.lastBaselineAnchor),
            total.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func set(counter: String, total count: Int) {
        displayText = counter
        if !isEditing { field.stringValue = counter }
        // The box fits the text (an editable field has no useful intrinsic width of its own).
        let textWidth = (counter as NSString).size(withAttributes: [.font: field.font as Any]).width
        boxWidth.constant = max(64, ceil(textWidth) + 28)
        total.stringValue = "/ \(count)"
    }

    /// Ends editing and shows the current page again.
    func cancelEditing() {
        guard isEditing else { return }
        window?.makeFirstResponder(nil)
    }

    /// QA: start editing as a click on the field does.
    func beginEditing() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private func setHighlighted(_ on: Bool) {
        box.layer?.borderWidth = on ? 2 : 1
        box.layer?.borderColor = (on ? Theme.accent : Theme.secondary.withAlphaComponent(0.4)).cgColor
    }

    // MARK: NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let text = field.stringValue
            // Empty, or the untouched "label (p N)" display: nothing to jump to and nothing to complain about.
            // A plain label is a go-to like any other (Return on "3" cycles through repeated labels).
            let untouchedDisplay = text == displayText && text.contains(" (p ")
            if !untouchedDisplay, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                _ = onCommit?(text)  // an unknown target beeps in the controller; the display is restored below
            }
            window?.makeFirstResponder(nil)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        field.stringValue = displayText
        setHighlighted(false)
    }
}

/// The timer block of the right column, top to bottom: elapsed time and its target, three small estimate
/// lines, then the Start/Pause and Reset buttons with the wall clock at the right end.
@MainActor
final class ClockTimerView: NSView {
    private let timeLabel = makeLabel("00:00", size: 38, weight: .semibold, monospacedDigits: true)
    private let targetLabel = makeLabel("", size: 14, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    private let clockLabel = makeLabel("", size: 22, weight: .medium, monospacedDigits: true)
    // Three small lines under the time: this slide (elapsed / estimate), the deck estimate with its margin,
    // and the projected end of the talk.
    private let slideLabel = makeLabel("slide 00:00 / ~00:00", size: 13, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    private let totalLabel = makeLabel("~00:00 (00:00\u{2013}00:00)", size: 13, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    private let endLabel = makeLabel("end ~00:00", size: 13, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    private let estimateStack = NSStackView()
    private let startButton = NoFocusButton(title: "Start", target: nil, action: nil)
    private let resetButton = NoFocusButton(title: "Reset", target: nil, action: nil)
    var onStartPause: (() -> Void)?
    var onReset: (() -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for button in [startButton, resetButton] {
            button.bezelStyle = .rounded
            button.refusesFirstResponder = true
            button.translatesAutoresizingMaskIntoConstraints = false
            button.target = self
        }
        startButton.action = #selector(startPressed)
        resetButton.action = #selector(resetPressed)
        addSubview(timeLabel)
        addSubview(targetLabel)
        estimateStack.orientation = .vertical
        estimateStack.alignment = .leading
        estimateStack.spacing = 0
        estimateStack.translatesAutoresizingMaskIntoConstraints = false
        for label in [slideLabel, totalLabel, endLabel] {
            estimateStack.addArrangedSubview(label)
            // The estimate lines never truncate: the other labels give way first.
            label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        }
        addSubview(clockLabel)
        addSubview(estimateStack)
        addSubview(startButton)
        addSubview(resetButton)
        NSLayoutConstraint.activate([
            timeLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            timeLabel.topAnchor.constraint(equalTo: topAnchor),
            targetLabel.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 8),
            targetLabel.lastBaselineAnchor.constraint(equalTo: timeLabel.lastBaselineAnchor),
            targetLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            estimateStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            estimateStack.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 4),
            estimateStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            startButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            startButton.topAnchor.constraint(equalTo: estimateStack.bottomAnchor, constant: 10),
            startButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            startButton.widthAnchor.constraint(equalToConstant: 76),
            resetButton.leadingAnchor.constraint(equalTo: startButton.trailingAnchor, constant: 6),
            resetButton.centerYAnchor.constraint(equalTo: startButton.centerYAnchor),
            resetButton.widthAnchor.constraint(equalToConstant: 66),
            clockLabel.leadingAnchor.constraint(greaterThanOrEqualTo: resetButton.trailingAnchor, constant: 8),
            clockLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            clockLabel.centerYAnchor.constraint(equalTo: startButton.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func startPressed() { onStartPause?() }
    @objc private func resetPressed() { onReset?() }

    var clockText: String {
        get { clockLabel.stringValue }
        set { clockLabel.stringValue = newValue }
    }
    var slideText: String { slideLabel.stringValue }
    var totalText: String { totalLabel.stringValue }
    var endText: String { endLabel.stringValue }

    func update(
        elapsed: TimeInterval, slideElapsed: TimeInterval, state: TimerModel.State, targetMinutes: Double?,
        speech: SpeechReadout
    ) {
        timeLabel.stringValue = TimerModel.format(elapsed)
        slideLabel.stringValue = "slide " + TimerModel.format(slideElapsed) + " / " + speech.slideText
        totalLabel.stringValue = speech.totalText
        endLabel.stringValue = speech.endText
        timeLabel.textColor = state == .running ? Theme.running : Theme.text
        startButton.title = state == .running ? "Pause" : (state == .paused ? "Resume" : "Start")
        if let targetMinutes {
            targetLabel.stringValue = "/ " + TimerModel.format(targetMinutes * 60)
        } else {
            targetLabel.stringValue = ""
        }
    }
}
