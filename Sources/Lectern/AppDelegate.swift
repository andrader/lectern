import AppKit
import LecternCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let options: LaunchOptions
    private let keyHandler = KeyHandler()
    private lazy var remoteHandler = RemoteHandler(names: options.remoteNames)
    private(set) var controller: PresentationController?
    private var launched = false
    private var pendingURLs: [URL] = []
    private var firstDocumentOpened = false
    private var qaHarness: QAHarness?
    private var reloader: DeckReloader?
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
        if !options.noRemote { remoteHandler.install() }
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
        return confirmQuit() ? .terminateNow : .terminateCancel
    }

    /// The alert currently running modally (the QA harness observes and answers it from a run-loop timer).
    private(set) var activeModal: QAHarness.Modal?

    /// UserDefaults key of the "Record Slide Timings" menu choice (off by default).
    static let recordTimingsKey = "recordSlideTimings"

    private var timingsEnabled: Bool {
        SlideTimingsCSV.shouldWrite(
            flag: options.timings, storedDefault: UserDefaults.standard.bool(forKey: Self.recordTimingsKey))
    }

    @objc func toggleRecordTimings(_ sender: NSMenuItem) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Self.recordTimingsKey), forKey: Self.recordTimingsKey)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleRecordTimings(_:)) {
            item.state = UserDefaults.standard.bool(forKey: Self.recordTimingsKey) ? .on : .off
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        reloader?.stop()
        controller?.finishTimings()
        keyHandler.uninstall()
        remoteHandler.uninstall()
        controller?.shutdown()
    }

    /// Modal panels and alerts get a window level above the full-screen audience window, otherwise they would
    /// open behind it (the QA run checks this for the quit alert: `alert.aboveAudience` in the state file).
    private static let modalLevel = AudienceWindowController.fullscreenLevel + 1

    private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        activeModal = .init(window: alert.window, title: alert.messageText, isPanel: false)
        defer { activeModal = nil }
        alert.window.level = Self.modalLevel
        return alert.runModal()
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
        panel.level = Self.modalLevel
        activeModal = .init(window: panel, title: panel.message, isPanel: true)
        defer { activeModal = nil }
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        } else if controller == nil {
            NSApp.terminate(nil)
        }
    }

    /// Opens `url` as the presentation. CLI `--page`/`--windowed` and the QA script apply to the first one only.
    /// Returns the new controller, or nil when nothing was replaced. `qaStep` is the QA `open:` step: it takes the
    /// real replace path, including the confirmation (plain QA runs skip it so File > Open stays non-blocking).
    @discardableResult
    private func open(_ url: URL, fromCLI: Bool = false, qaStep: Bool = false) -> PresentationController? {
        if controller?.isPresenting == true, options.qaScript == nil || qaStep, !confirmReplace() { return nil }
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
            return nil
        }

        let first = !firstDocumentOpened
        firstDocumentOpened = true
        // Shut the old presentation down first: its close must not reset the presentation options (Dock and
        // menu bar hiding) that the new full-screen audience window is about to set.
        reloader?.stop()
        reloader = nil
        controller?.finishTimings()
        controller?.shutdown()
        controller = nil
        keyHandler.controller = nil
        remoteHandler.controller = nil
        let next = PresentationController(
            deck: deck,
            windowed: options.windowed,
            startPage: first ? options.page : nil,
            estimator: options.speechEstimator
        )
        controller = next
        next.recordingEnabled = { [weak self] in self?.timingsEnabled ?? false }
        keyHandler.controller = next
        remoteHandler.controller = next
        next.start()
        if !options.noReload {
            let watcher = DeckReloader(controller: next)
            reloader = watcher
            watcher.start()
        }
        NSApp.activate()

        if first, let script = options.qaScript {
            let harness = QAHarness(
                controller: next,
                steps: script,
                outDir: options.qaOut,
                quitWhenDone: options.qaQuitWhenDone,
                activeModal: { [weak self] in self?.activeModal },
                openPanel: { [weak self] in self?.openDocument(nil) },
                openDocument: { [weak self] url in self?.open(url, qaStep: true) },
                quit: { [weak self] in
                    self?.forceQuit = true
                    NSApp.terminate(nil)
                }
            )
            qaHarness = harness
            Task { await harness.run() }
        }
        return next
    }
}
