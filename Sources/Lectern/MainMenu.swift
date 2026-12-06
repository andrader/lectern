import AppKit
import LecternCore

/// Programmatic main menu. Single-letter shortcuts (b, s, f, p, ...) are handled by `KeyHandler`, so the
/// items for them carry no key equivalent.
@MainActor
enum MainMenu {
    /// Menu items store the `KeyCommand` to run in `representedObject`.
    final class CommandBox {
        let command: KeyCommand
        init(_ command: KeyCommand) { self.command = command }
    }

    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        // Application menu
        let appMenu = submenu(in: main, title: "Lectern")
        appMenu.addItem(withTitle: "About Lectern", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Lectern", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Lectern", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File
        let file = submenu(in: main, title: "File")
        let open = NSMenuItem(title: "Open...", action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "o")
        open.target = target
        file.addItem(open)
        file.addItem(.separator())
        let close = NSMenuItem(title: "Close (Quit)", action: #selector(AppDelegate.closeWindow(_:)), keyEquivalent: "w")
        close.target = target
        file.addItem(close)

        // Edit: lets the notes text be copied (Cmd+C goes to the first responder).
        let edit = submenu(in: main, title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // View
        let view = submenu(in: main, title: "View")
        addCommand("Toggle Full Screen (F)", .toggleFullscreen, to: view, target: target)
        addCommand("Swap Screens (S)", .swapScreens, to: view, target: target)
        addCommand("Black Out (B)", .toggleBlackout, to: view, target: target)
        view.addItem(.separator())
        addCommand("Larger Notes (+)", .notesLarger, to: view, target: target)
        addCommand("Smaller Notes (-)", .notesSmaller, to: view, target: target)
        view.addItem(.separator())
        addCommand("Toggle Video (V)", .toggleVideo, to: view, target: target)

        // Timer
        let timer = submenu(in: main, title: "Timer")
        addCommand("Start / Pause (P)", .toggleTimer, to: timer, target: target)
        addCommand("Reset", .resetTimer, to: timer, target: target)  // no key equivalent: too easy to hit by accident
        timer.addItem(.separator())
        let record = NSMenuItem(title: "Record Slide Timings", action: #selector(AppDelegate.toggleRecordTimings(_:)), keyEquivalent: "")
        record.target = target
        timer.addItem(record)

        // Window
        let window = submenu(in: main, title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = window
        return main
    }

    private static func submenu(in main: NSMenu, title: String) -> NSMenu {
        let item = NSMenuItem()
        main.addItem(item)
        let menu = NSMenu(title: title)
        item.submenu = menu
        return menu
    }

    private static func addCommand(_ title: String, _ command: KeyCommand, to menu: NSMenu, target: AppDelegate) {
        let item = NSMenuItem(title: title, action: #selector(AppDelegate.performMenuCommand(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = CommandBox(command)
        menu.addItem(item)
    }
}
