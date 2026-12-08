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
        // While text is being edited (the counter field) every key belongs to the field: no navigation, no
        // shortcuts, Esc cancels the edit instead of quitting.
        if let text = window.firstResponder as? NSTextView, text.isEditable { return false }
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
        // Swallow stray plain keys so the responder chain does not beep during a talk. Command/Control/Option
        // combinations stay with the menus.
        return !(input.command || input.control || input.option)
    }
}
