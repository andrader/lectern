import AppKit
import LecternCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private let keyHandler = KeyHandler()
    private(set) var controller: PresentationController?
    private var launched = false
    private var pendingURLs: [URL] = []
    private var firstDocumentOpened = false
    private var qaHarness: QAHarness?
    /// Set when the app must quit without asking (QA `quit`, confirmed alert).
    var forceQuit = false

    init(options: LaunchOptions) {
        self.options = options
        super.init()
    }

    // MARK: - Application lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        NSApp.mainMenu = MainMenu.build(target: self)
        keyHandler.install()
        NSApp.activate()

        if let url = options.resolvedPDFURL() {
            open(url)
        } else if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            open(urls[0])
        } else {
            // Give `application(_:open:)` a moment to deliver a Finder/Dock document before asking.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.controller == nil else { return }
                self.showOpenPanel()
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.isFileURL }) else { return }
        if launched {
            open(url)
        } else {
            pendingURLs.append(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if forceQuit || !(controller?.isPresenting ?? false) { return .terminateNow }
        return confirmQuit() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        keyHandler.uninstall()
        controller?.shutdown()
    }

    private func confirmQuit() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Quit presentation?"
        alert.informativeText = "The presentation is running. Quit Lectern anyway?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Documents

    @objc func openDocument(_ sender: Any?) {
        showOpenPanel()
    }

    @objc func performMenuCommand(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? MainMenu.CommandBox else { return }
        controller?.perform(box.command)
    }

    private func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a PDF to present"
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        } else if controller == nil {
            NSApp.terminate(nil)
        }
    }

    /// Opens `url` as the presentation. CLI `--page`/`--windowed` and the QA script apply to the first one only.
    private func open(_ url: URL) {
        let deck: Deck
        do {
            deck = try Deck(url: url)
        } catch {
            printStderr("lectern: \(error)")
            if options.qaScript != nil {
                exit(1)
            }
            let alert = NSAlert()
            alert.messageText = "Cannot open the document"
            alert.informativeText = "\(error)"
            alert.alertStyle = .critical
            alert.runModal()
            if controller == nil { NSApp.terminate(nil) }
            return
        }

        let first = !firstDocumentOpened
        firstDocumentOpened = true
        let previous = controller
        let next = PresentationController(
            deck: deck,
            windowed: first && options.windowed,
            startPage: first ? options.page : nil
        )
        controller = next
        keyHandler.controller = next
        next.start()
        previous?.shutdown()
        NSApp.activate()

        if first, let script = options.qaScript {
            let harness = QAHarness(
                controller: next,
                steps: script,
                outDir: options.qaOut,
                quitWhenDone: options.qaQuitWhenDone,
                quit: { [weak self] in
                    self?.forceQuit = true
                    NSApp.terminate(nil)
                }
            )
            qaHarness = harness
            Task { await harness.run() }
        }
    }
}
