import AppKit
import LecternCore

/// Hidden automation (`--qa-script`, `--qa-out`, `--qa-quit`); see PLAN 1.6.
///
/// Steps run on the main actor after the first render settled. `key:` steps go through the very same
/// `KeyMapper` / `perform` path as real key events. Screenshots are `cacheDisplay` renderings of each
/// window's content view (no screen-recording permission needed).
@MainActor
final class QAHarness {
    private let controller: PresentationController
    private let steps: [QAStep]
    private let outDir: URL
    private let quitWhenDone: Bool
    private let quit: () -> Void
    private let pendingAlert: () -> NSAlert?
    private let answerAlert: (Bool) -> Bool
    private var shotCounter = 0

    init(
        controller: PresentationController,
        steps: [QAStep],
        outDir: URL?,
        quitWhenDone: Bool,
        pendingAlert: @escaping () -> NSAlert?,
        answerAlert: @escaping (Bool) -> Bool,
        quit: @escaping () -> Void
    ) {
        self.pendingAlert = pendingAlert
        self.answerAlert = answerAlert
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

        for step in steps {
            switch step {
            case .key(let name):
                if let input = KeyInput.fromQAKeyName(name) {
                    controller.handleKey(input)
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
            case .alert(let confirm):
                let answered = answerAlert(confirm)
                qaPrint("alert:\(confirm ? "confirm" : "cancel") \(answered ? "answered" : "none pending")")
                // Let the sheet end (and a cancelled quit settle) before the next step.
                try? await Task.sleep(for: .milliseconds(200))
            case .resize(let target, let width, let height):
                let window = target == .audience ? controller.audience.window : controller.presenter.window
                window.setContentSize(NSSize(width: width, height: height))
                window.contentView?.layoutSubtreeIfNeeded()
                qaPrint("resized \(target.rawValue) content=\(window.contentLayoutRect.size)")
            case .nextLogical:
                controller.perform(.nextLogical)
            case .prevLogical:
                controller.perform(.previousLogical)
            case .quit:
                finish()
                return
            }
        }
        if quitWhenDone { finish() }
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
        state["timerText"] = presenter.timerText
        state["audienceBlackedOut"] = audience.slideView.blackedOut
        let alert = pendingAlert()
        state["alertShown"] = alert != nil
        state["alertTitle"] = alert?.messageText ?? NSNull()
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
