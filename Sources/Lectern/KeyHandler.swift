import AppKit
import LecternCore

/// Local key-down monitor: keys reach the controller whichever window is key. Command/Control/Option
/// combinations are left alone so menu key equivalents keep working.
@MainActor
final class KeyHandler {
    weak var controller: PresentationController?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let controller, NSApp.modalWindow == nil, let window = event.window, controller.owns(window: window) else {
            return false
        }
        let flags = event.modifierFlags
        let input = KeyInput(
            characters: event.charactersIgnoringModifiers ?? "",
            keyCode: event.keyCode,
            shift: flags.contains(.shift),
            command: flags.contains(.command),
            option: flags.contains(.option),
            control: flags.contains(.control)
        )
        controller.audience.hideCursorIfFullscreen()
        if controller.handleKey(input, isRepeat: event.isARepeat, hardware: true) { return true }
        // Swallow stray plain keys so the responder chain does not beep during a talk, unless a text view
        // that can be edited has focus. Command/Control/Option combinations stay with the menus.
        if input.command || input.control || input.option { return false }
        if let text = window.firstResponder as? NSTextView, text.isEditable { return false }
        return true
    }
}
