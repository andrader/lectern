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

/// Button that never takes keyboard focus, so Space/arrows keep driving the slides.
final class NoFocusButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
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

/// "52 (p 53) / 100".
@MainActor
final class CounterLabel: NSView {
    private let value = makeLabel("", size: 34, weight: .bold, monospacedDigits: true)
    private let total = makeLabel("", size: 22, weight: .regular, color: Theme.secondary, monospacedDigits: true)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(value)
        addSubview(total)
        // When space is short the label truncates, never the "/ N" part.
        total.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(260), for: .horizontal)
        NSLayoutConstraint.activate([
            value.leadingAnchor.constraint(equalTo: leadingAnchor),
            value.topAnchor.constraint(equalTo: topAnchor),
            value.bottomAnchor.constraint(equalTo: bottomAnchor),
            total.leadingAnchor.constraint(equalTo: value.trailingAnchor, constant: 6),
            total.lastBaselineAnchor.constraint(equalTo: value.lastBaselineAnchor),
            total.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func set(counter: String, total count: Int) {
        value.stringValue = counter
        total.stringValue = "/ \(count)"
    }
}

/// Elapsed time with Start/Pause and Reset buttons.
@MainActor
final class ClockTimerView: NSView {
    private let timeLabel = makeLabel("00:00", size: 42, weight: .semibold, monospacedDigits: true)
    private let targetLabel = makeLabel("", size: 14, weight: .regular, color: Theme.secondary, monospacedDigits: true)
    // Three small lines next to the time: this slide (elapsed / estimate), the deck estimate with its margin,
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
            // The estimate lines never truncate: the bar's other labels give way first.
            label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        }
        addSubview(estimateStack)
        addSubview(startButton)
        addSubview(resetButton)
        NSLayoutConstraint.activate([
            timeLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            targetLabel.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 8),
            targetLabel.lastBaselineAnchor.constraint(equalTo: timeLabel.lastBaselineAnchor),
            estimateStack.leadingAnchor.constraint(equalTo: targetLabel.trailingAnchor, constant: 10),
            estimateStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            startButton.leadingAnchor.constraint(equalTo: estimateStack.trailingAnchor, constant: 14),
            startButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            startButton.widthAnchor.constraint(equalToConstant: 76),
            resetButton.leadingAnchor.constraint(equalTo: startButton.trailingAnchor, constant: 6),
            resetButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            resetButton.widthAnchor.constraint(equalToConstant: 66),
            resetButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func startPressed() { onStartPause?() }
    @objc private func resetPressed() { onReset?() }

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
