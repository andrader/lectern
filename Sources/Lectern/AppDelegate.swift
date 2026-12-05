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
            open(url, fromCLI: true)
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

    /// False: closing a window is routed to `NSApp.terminate` by the window delegates, and replacing a deck
    /// closes every window of the old one for a moment, which must not end the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if forceQuit || !(controller?.isPresenting ?? false) { return .terminateNow }
        // QA runs show the same confirmation as a sheet on the presenter window instead of a blocking modal,
        // so the harness can observe and answer it (`alert:cancel`, `alert:confirm`).
        if options.qaScript != nil, let window = controller?.presenter.window {
            // Cancel this terminate right away (a `.terminateLater` nested loop would starve the harness)
            // and quit for real from the sheet's completion when Quit was pressed.
            guard qaPendingAlert == nil else { return .terminateCancel }
            let alert = makeQuitAlert()
            qaPendingAlert = alert
            alert.beginSheetModal(for: window) { [weak self] response in
                self?.qaPendingAlert = nil
                if response == .alertFirstButtonReturn {
                    self?.forceQuit = true
                    NSApp.terminate(nil)
                }
            }
            return .terminateCancel
        }
        return confirmQuit() ? .terminateNow : .terminateCancel
    }

    /// QA only: the quit confirmation currently shown as a sheet, if any.
    private(set) var qaPendingAlert: NSAlert?

    /// QA only: presses the first (confirm) or the second (cancel) button of the pending alert.
    func qaAnswerAlert(confirm: Bool) -> Bool {
        guard let alert = qaPendingAlert, alert.buttons.indices.contains(confirm ? 0 : 1) else { return false }
        alert.buttons[confirm ? 0 : 1].performClick(nil)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        keyHandler.uninstall()
        controller?.shutdown()
    }

    /// Runs a modal panel or alert so it is visible even above a full-screen audience window.
    private func runModalVisible<T>(_ body: () -> T) -> T {
        if let audience = controller?.audience { return audience.withWindowLowered(body) }
        return body()
    }

    private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        alert.window.level = AudienceWindowController.fullscreenLevel + 1
        return runModalVisible { alert.runModal() }
    }

    private func makeQuitAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Quit presentation?"
        alert.informativeText = "The presentation is running. Quit Lectern anyway?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    private func confirmQuit() -> Bool {
        runAlert(makeQuitAlert()) == .alertFirstButtonReturn
    }

    private func confirmReplace() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace the running presentation?"
        alert.informativeText = "A presentation is running. Opening another document ends it."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return runAlert(alert) == .alertFirstButtonReturn
    }

    // MARK: - Documents

    @objc func openDocument(_ sender: Any?) {
        showOpenPanel()
    }

    /// File > Close (Cmd+W): closing a window is a quit request, same as the window's close button.
    @objc func closeWindow(_ sender: Any?) {
        NSApp.terminate(nil)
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
        panel.level = AudienceWindowController.fullscreenLevel + 1
        if runModalVisible({ panel.runModal() }) == .OK, let url = panel.url {
            open(url)
        } else if controller == nil {
            NSApp.terminate(nil)
        }
    }

    /// Opens `url` as the presentation. CLI `--page`/`--windowed` and the QA script apply to the first one only.
    private func open(_ url: URL, fromCLI: Bool = false) {
        if controller?.isPresenting == true, options.qaScript == nil, !confirmReplace() { return }
        let deck: Deck
        do {
            deck = try Deck(url: url)
        } catch {
            let reason = FileManager.default.fileExists(atPath: url.path) ? "\(error)" : "no such file"
            printStderr("lectern: cannot open \(url.path): \(reason)")
            // A path given on the command line (or any QA run) is a plain failure: no dialog, exit code 1.
            if fromCLI || options.qaScript != nil { exit(1) }
            let alert = NSAlert()
            alert.messageText = "Cannot open the document"
            alert.informativeText = "\(url.path): \(reason)"
            alert.alertStyle = .critical
            _ = runAlert(alert)
            // Never leave the app windowless and stuck: ask for another document (Cancel quits).
            if controller == nil {
                Task { [weak self] in self?.showOpenPanel() }
            }
            return
        }

        let first = !firstDocumentOpened
        firstDocumentOpened = true
        // Shut the old presentation down first: its close must not reset the presentation options (Dock and
        // menu bar hiding) that the new full-screen audience window is about to set.
        controller?.shutdown()
        controller = nil
        keyHandler.controller = nil
        let next = PresentationController(
            deck: deck,
            windowed: options.windowed,
            startPage: first ? options.page : nil
        )
        controller = next
        keyHandler.controller = next
        next.start()
        NSApp.activate()

        if first, let script = options.qaScript {
            let harness = QAHarness(
                controller: next,
                steps: script,
                outDir: options.qaOut,
                quitWhenDone: options.qaQuitWhenDone,
                pendingAlert: { [weak self] in self?.qaPendingAlert },
                answerAlert: { [weak self] confirm in self?.qaAnswerAlert(confirm: confirm) ?? false },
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
