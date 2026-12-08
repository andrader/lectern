import AppKit
import LecternCore

/// Hidden automation (`--qa-script`, `--qa-out`, `--qa-quit`); see PLAN 1.6.
///
/// Steps run on the main actor after the first render settled. `key:` steps go through the very same
/// `KeyMapper` / `perform` path as real key events. Screenshots are `cacheDisplay` renderings of each
/// window's content view (no screen-recording permission needed).
@MainActor
final class QAHarness {
    /// Replaced by the new controller after an `open:` step swaps the deck.
    private var controller: PresentationController
    private let openDocument: (URL) -> PresentationController?
    private let steps: [QAStep]
    private let outDir: URL
    private let quitWhenDone: Bool
    private let quit: () -> Void
    private let activeModal: () -> Modal?
    private let openPanel: () -> Void
    private var shotCounter = 0

    /// A modal window (alert or open panel) currently inside `runModal`.
    struct Modal {
        let window: NSWindow
        let title: String
        let isPanel: Bool
    }

    // Alerts run modally (`runModal`), which starves Tasks, so a timer in the common and modal-panel run-loop
    // modes watches for them. It answers each alert, in order, with the answers of the script's `alert:` steps.
    private var alertAnswers: [Bool] = []
    private var alertsHandled = 0
    private var alertSteps = 0
    private var alertTimer: Timer?
    private var alertFirstSeen: (window: NSWindow, at: Date)?
    private var lastAlertEvidence: [String: Any]?
    private var lastPanelEvidence: [String: Any]?

    init(
        controller: PresentationController,
        steps: [QAStep],
        outDir: URL?,
        quitWhenDone: Bool,
        activeModal: @escaping () -> Modal?,
        openPanel: @escaping () -> Void,
        openDocument: @escaping (URL) -> PresentationController?,
        quit: @escaping () -> Void
    ) {
        self.openDocument = openDocument
        self.activeModal = activeModal
        self.openPanel = openPanel
        self.controller = controller
        self.steps = steps
        self.outDir = outDir ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lectern-qa", isDirectory: true)
        self.quitWhenDone = quitWhenDone
        self.quit = quit
    }

    func run() async {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        controller.videoController?.qaCaptureEnabled = true
        qaPrint("windows audience=\(controller.audience.window.windowNumber) presenter=\(controller.presenter.window.windowNumber)")
        await controller.settleRendering()
        qaPrint("ready out=\(outDir.path)")
        startAlertWatcher()

        for step in steps {
            switch step {
            case .key(let name):
                if let input = KeyInput.fromQAKeyName(name) {
                    if controller.presenter.isEditingCounter {
                        typeIntoCounter(input)  // the real event path: the key monitor must let the field have it
                    } else {
                        controller.handleKey(input)
                    }
                } else {
                    qaPrint("unknown key \(name)")
                }
            case .page(let number):
                controller.go(toPageNumber: number)
            case .wait(let ms):
                try? await Task.sleep(for: .milliseconds(ms))
            case .shot(let name):
                shotCounter += 1
                let label = name ?? "shot\(shotCounter)"
                await controller.settleRendering()
                await writeShot(label)
                writeState(label)
            case .state(let name):
                shotCounter += 1
                writeState(name ?? "state\(shotCounter)")
            case .focus(let target):
                switch target {
                case .audience: controller.audience.window.makeKeyAndOrderFront(nil)
                case .presenter: controller.presenter.window.makeKeyAndOrderFront(nil)
                }
            case .clickVideo:
                clickVideo()
            case .click(let target, let secondary):
                click(target, secondary: secondary)
            case .scroll(let down, let target):
                scroll(down: down, over: target)
            case .alert(let confirm):
                // The alert may already have been answered (it can appear while an earlier step waits) or may
                // still be on its way (`q` quits from a deferred call): wait up to 2 s.
                let index = alertSteps
                alertSteps += 1
                let deadline = Date().addingTimeInterval(2)
                while alertsHandled <= index, Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                let answered = alertsHandled > index
                if !answered { alertsHandled = index + 1 }  // give up on this one; later alerts use later answers
                qaPrint("alert:\(confirm ? "confirm" : "cancel") \(answered ? "answered" : "none pending")")
                try? await Task.sleep(for: .milliseconds(200))  // let a cancelled quit settle
            case .resize(let target, let width, let height):
                let window = target == .audience ? controller.audience.window : controller.presenter.window
                window.setContentSize(NSSize(width: width, height: height))
                window.contentView?.layoutSubtreeIfNeeded()
                qaPrint("resized \(target.rawValue) content=\(window.contentLayoutRect.size)")
            case .nextLogical:
                controller.perform(.nextLogical)
            case .prevLogical:
                controller.perform(.previousLogical)
            case .openPanel:
                // Blocks in `runModal` until the watcher timer has recorded the panel and cancelled it.
                openPanel()
                qaPrint("openpanel done")
            case .resetTimer:
                controller.perform(.resetTimer)
            case .open(let path):
                // Same path as File > Open, replace confirmation included (answered by an `alert:` step).
                if let next = openDocument(URL(fileURLWithPath: path)) {
                    controller = next
                    controller.videoController?.qaCaptureEnabled = true
                    await controller.settleRendering()
                    qaPrint("open replaced deck with \(path)")
                } else {
                    qaPrint("open kept the current deck (\(path) not opened)")
                }
            case .quit:
                finish()
                return
            }
        }
        if quitWhenDone { finish() }
    }

    private func startAlertWatcher() {
        alertAnswers = steps.compactMap { if case .alert(let confirm) = $0 { confirm } else { nil } }
        guard !alertAnswers.isEmpty || steps.contains(.openPanel) else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchAlert() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        alertTimer = timer
    }

    /// Runs inside the modal session. Once an alert has been on screen for a moment (so its occlusion state is
    /// settled) it records the evidence and presses the scripted button via `stopModal`.
    private func watchAlert() {
        guard let modal = activeModal(), NSApp.modalWindow === modal.window, modal.isPanel || alertsHandled < alertAnswers.count
        else {
            alertFirstSeen = nil
            return
        }
        let seen = alertFirstSeen?.window === modal.window ? alertFirstSeen!.at : Date()
        alertFirstSeen = (modal.window, seen)
        guard Date().timeIntervalSince(seen) >= 0.3 else { return }
        alertFirstSeen = nil
        if modal.isPanel {
            lastPanelEvidence = alertEvidence(modal)
            NSApp.stopModal(withCode: .cancel)
            return
        }
        lastAlertEvidence = alertEvidence(modal)
        let confirm = alertAnswers[alertsHandled]
        alertsHandled += 1
        NSApp.stopModal(withCode: confirm ? .alertFirstButtonReturn : .alertSecondButtonReturn)
    }

    private func alertEvidence(_ modal: Modal) -> [String: Any] {
        let window = modal.window
        let audience = controller.audience.window
        let ordered = NSApp.orderedWindows
        let alertIndex = ordered.firstIndex(of: window)
        let audienceFrame = audience.frame
        let screens = NSScreen.screens.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }
        let audienceIndex = ordered.firstIndex(of: audience)
        // The window server's own front-to-back list of this process's on-screen windows (no permission needed
        // for numbers, layers and bounds): the ground truth for "is the alert above the audience window".
        let onScreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        let numbers = onScreen.compactMap { $0[kCGWindowNumber as String] as? Int }
        let alertRank = numbers.firstIndex(of: window.windowNumber)
        let audienceRank = numbers.firstIndex(of: audience.windowNumber)
        var above = false
        if let alertRank { above = audienceRank.map { alertRank < $0 } ?? true }
        return [
            "windowNumber": window.windowNumber,
            "audienceWindowNumber": audience.windowNumber,
            "onScreenOrder": onScreen.map { info -> [String: Any] in
                ["number": info[kCGWindowNumber as String] ?? NSNull(), "layer": info[kCGWindowLayer as String] ?? NSNull(),
                 "bounds": info[kCGWindowBounds as String] ?? NSNull()]
            },
            "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
            "audienceFrame": [audienceFrame.minX, audienceFrame.minY, audienceFrame.width, audienceFrame.height],
            "overlapsAudience": window.frame.intersects(audienceFrame),
            "screens": screens,
            "alertOnScreen": alertRank != nil,
            "alertShown": true,
            "title": modal.title,
            "level": window.level.rawValue,
            "isVisible": window.isVisible,
            "occlusionVisible": window.occlusionState.contains(.visible),
            "orderedIndex": alertIndex.map { $0 as Any } ?? NSNull(),
            "audienceLevel": audience.level.rawValue,
            "audienceVisible": audience.isVisible,
            "audienceFullscreen": controller.audience.isFullscreen,
            "audienceOrderedIndex": audienceIndex.map { $0 as Any } ?? NSNull(),
            "aboveAudience": above,
        ]
    }

    private func finish() {
        qaPrint("done")
        quit()
    }

    private func clickVideo() {
        let page = controller.navigator.current
        guard let link = controller.deck.videoLinks(at: page).first else {
            qaPrint("click:video found no video link on page \(page + 1)")
            return
        }
        let center = CGPoint(x: link.rectInPage.midX, y: link.rectInPage.midY)
        controller.handleClick(pageIndex: page, pointInPage: center)
    }

    // MARK: - Pointer and text input

    private func pointerView(_ target: QAPointerTarget) -> (window: NSWindow, view: NSView) {
        let presenter = controller.presenter!
        switch target {
        case .slide(.audience): return (controller.audience.window, controller.audience.slideView)
        case .slide(.presenter): return (presenter.window, presenter.currentView)
        case .notes: return (presenter.window, presenter.notesTextView)
        case .preview: return (presenter.window, presenter.nextView)
        case .counter: return (presenter.window, presenter.counterView)
        }
    }

    /// A synthetic click at the centre of the target, through `NSWindow.sendEvent` (hit testing included). The
    /// matching mouse-up is queued first so views that track the mouse (the notes text) return at once.
    /// Navigation clicks share the 30 ms throttle of real input: put `wait:40` between two of them.
    /// `click:counter` focuses the field directly instead (see `QAStep.click`).
    private func click(_ target: QAPointerTarget, secondary: Bool) {
        if target == .counter {
            controller.presenter.beginEditingCounter()
            return
        }
        let (window, view) = pointerView(target)
        let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let now = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: center, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(secondary ? .rightMouseDown : .leftMouseDown),
            let up = event(secondary ? .rightMouseUp : .leftMouseUp)
        else { return }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
    }

    /// A synthetic mouse-wheel notch delivered to the target view (a trackpad gesture cannot be synthesised
    /// here; `ScrollStepper` has its unit tests).
    private func scroll(down: Bool, over target: QAPointerTarget) {
        guard let cg = CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: down ? -1 : 1, wheel2: 0, wheel3: 0),
            let event = NSEvent(cgEvent: cg)
        else { return }
        let (_, view) = pointerView(target)
        if target == .notes, let scrollView = view.enclosingScrollView {
            scrollView.scrollWheel(with: event)
        } else {
            view.scrollWheel(with: event)
        }
    }

    /// Delivers a key to the presenter window through `NSApp.sendEvent`, i.e. through the key monitor, as a
    /// keyboard would while the counter field is being edited.
    private func typeIntoCounter(_ input: KeyInput) {
        let window = controller.presenter.window
        var flags: NSEvent.ModifierFlags = []
        if input.shift { flags.insert(.shift) }
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: input.characters,
            charactersIgnoringModifiers: input.characters, isARepeat: false,
            keyCode: input.keyCode == KeyCode.unknown ? 0 : input.keyCode)
        else { return }
        NSApp.sendEvent(event)
    }

    // MARK: - Output

    private func writeShot(_ name: String) async {
        let frame = await controller.videoController?.qaVideoFrame()
        writePNG(window: controller.audience.window, slide: controller.audience.slideView, videoFrame: frame,
                 to: outDir.appendingPathComponent("\(name)-audience.png"))
        writePNG(window: controller.presenter.window, slide: controller.presenter.currentView, videoFrame: frame,
                 to: outDir.appendingPathComponent("\(name)-presenter.png"))
    }

    /// `cacheDisplay` does not capture `AVPlayerLayer`, so the current video frame is composited at the video
    /// layer's frame (QA only; shows what the player layer displays on screen).
    private func writePNG(window: NSWindow, slide: SlideView, videoFrame: CGImage?, to url: URL) {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            qaPrint("cannot create bitmap for \(url.lastPathComponent)")
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        if let videoFrame, let local = controller.videoController?.qaVideoRect(in: slide),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        {
            let inContent = content.convert(local, from: slide)
            let target = Geometry.fitRect(
                content: CGSize(width: videoFrame.width, height: videoFrame.height), in: inContent)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSImage(cgImage: videoFrame, size: target.size).draw(
                in: target, from: .zero, operation: .sourceOver,
                fraction: slide.dimmed ? CGFloat(SlideView.dimmedOpacity) : 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: url)
            qaPrint("shot \(url.path)")
        } catch {
            qaPrint("cannot write \(url.path): \(error)")
        }
    }

    private func windowInfo(_ window: NSWindow, fullscreen: Bool) -> [String: Any] {
        let f = window.frame
        return [
            "windowNumber": window.windowNumber,
            "frame": [f.minX, f.minY, f.width, f.height],
            "fullscreen": fullscreen,
            "visible": window.isVisible,
            "key": window.isKeyWindow,
            "borderless": !window.styleMask.contains(.titled),
            "screenFrame": window.screen.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] } ?? [],
        ]
    }

    private func writeState(_ name: String) {
        var state = controller.qaState
        let audience = controller.audience!
        let presenter = controller.presenter!
        var windows: [String: Any] = [
            "audience": windowInfo(audience.window, fullscreen: audience.isFullscreen),
            "presenter": windowInfo(presenter.window, fullscreen: false),
        ]
        windows["keyWindow"] = audience.window.isKeyWindow ? "audience" : (presenter.window.isKeyWindow ? "presenter" : "none")
        state["windows"] = windows
        state["clock"] = presenter.clockText
        state["counterField"] = presenter.counterFieldText
        state["counterEditing"] = presenter.isEditingCounter
        state["notesScrollOffset"] = presenter.notesScrollOffset
        state["timerText"] = presenter.timerText
        state["estimateLabels"] = presenter.estimateTexts
        state["audienceBlackedOut"] = audience.slideView.blackedOut
        // The most recent alert shown (and answered) during this run, with its visibility evidence.
        state["alertShown"] = lastAlertEvidence != nil
        state["alertTitle"] = lastAlertEvidence?["title"] ?? NSNull()
        state["alert"] = lastAlertEvidence ?? NSNull()
        state["openPanel"] = lastPanelEvidence ?? NSNull()
        let url = outDir.appendingPathComponent("\(name).json")
        do {
            let data = try JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
            qaPrint("state \(url.path)")
        } catch {
            qaPrint("cannot write \(url.path): \(error)")
        }
    }
}
