import AppKit
import LecternCore

if CommandLine.arguments.contains("--version") {
    print("Lectern \(LecternVersion.current)")
    exit(0)
}

@MainActor
final class StubAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = StubAppDelegate()
    app.delegate = delegate
    // Minimal main menu so Cmd+Q quits.
    let mainMenu = NSMenu()
    let appItem = NSMenuItem()
    mainMenu.addItem(appItem)
    let appMenu = NSMenu()
    appMenu.addItem(
        withTitle: "Quit Lectern",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
    appItem.submenu = appMenu
    app.mainMenu = mainMenu
    app.run()
}
