import AVFoundation
import AppKit
import LecternCore

/// Inline video playback over a link rect, in both windows.
///
/// One `AVPlayer` feeds two `AVPlayerLayer`s: one inside the audience slide view's `overlayLayer`, one inside
/// the presenter's current-slide `overlayLayer`. A single player has a single audio output, so the audience
/// hears the sound and the presenter view is silent by construction. Blackout hides the audience overlay
/// layer (`SlideView.blackedOut`) and pauses the video, which resumes when the blackout ends.
///
/// Failures (missing file, unplayable item) never crash: the presenter shows a small badge over the link rect
/// and the audience shows nothing.
@MainActor
final class VideoOverlayController: VideoControlling, PresentationObserver {
    /// One window's view of the video: a black rect holding the player layer.
    private final class Surface {
        let view: SlideView
        let container = CALayer()
        let playerLayer = AVPlayerLayer()

        init(view: SlideView) {
            self.view = view
            container.backgroundColor = NSColor.black.cgColor
            container.masksToBounds = true
            playerLayer.videoGravity = .resizeAspect
            playerLayer.backgroundColor = NSColor.black.cgColor
            container.addSublayer(playerLayer)
        }
    }

    private final class Hint {
        let link: VideoLink
        let layer = CALayer()
        let label = CATextLayer()

        init(link: VideoLink) {
            self.link = link
            layer.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
            layer.borderWidth = 1.5
            layer.cornerRadius = 3
            label.string = "\u{25B6} v"
            label.fontSize = 12
            label.foregroundColor = NSColor.white.cgColor
            label.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
            label.alignmentMode = .center
            label.cornerRadius = 3
            layer.addSublayer(label)
        }
    }

    private unowned let controller: PresentationController
    private var surfaces: [Surface] = []
    private var hints: [Hint] = []
    private var badge: CATextLayer?
    private var badgeLink: VideoLink?

    private var link: VideoLink?
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var ended = false
    private var lastError: String?
    private var missing = false
    /// True while the video is paused only because the audience is blacked out.
    private var pausedByBlackout = false

    // QA frame capture (see `VideoControlling.qaCaptureEnabled`).
    var qaCaptureEnabled = false
    private var videoOutput: AVPlayerItemVideoOutput?
    private var lastQAFrame: CGImage?
    private lazy var ciContext = CIContext()

    init(controller: PresentationController) {
        self.controller = controller
        controller.addObserver(self)
        let views = [controller.audience.slideView, controller.presenter.currentView]
        for view in views {
            view.onLayout = { [weak self] in self?.layoutAll() }
        }
    }

    private var audienceView: SlideView { controller.audience.slideView }
    private var presenterView: SlideView { controller.presenter.currentView }
    private var currentPage: Int { controller.navigator.current }

    // MARK: - VideoControlling

    func toggle() {
        if link != nil || badge != nil {
            stop()
            return
        }
        guard let first = controller.deck.videoLinks(at: currentPage).first else { return }
        start(first)
    }

    func stop() {
        teardownPlayback()
        removeBadge()
        lastError = nil
        missing = false
    }

    // The shutter remote's controls (see `RemoteAction`). Like clicks, none of them makes sound while the
    // audience is blacked out: what would play is deferred to the end of the blackout (`pausedByBlackout`).

    var remoteState: RemoteVideoState {
        if let player {
            if ended { return .ended }
            // A video held back by a blackout is still "playing" as far as the user is concerned.
            return player.rate > 0 || pausedByBlackout ? .playing : .paused
        }
        // A missing, unsupported or failed video shows a badge: the remote just navigates.
        guard badge == nil, let first = controller.deck.videoLinks(at: currentPage).first, Self.isPlayable(first) else {
            return .none
        }
        return .notStarted
    }

    func playVideo() {
        if link != nil {
            resumeVideo()
        } else {
            guard badge == nil, let first = controller.deck.videoLinks(at: currentPage).first else { return }
            start(first)
        }
    }

    func pauseVideo() {
        guard let player else { return }
        pausedByBlackout = false
        player.pause()
    }

    func resumeVideo() {
        guard let player else { return }
        if ended {
            ended = false
            player.seek(to: .zero)
        }
        if controller.blackout {
            pausedByBlackout = true
            return
        }
        pausedByBlackout = false
        player.play()
    }

    func handleClick(pageIndex: Int, pointInPage: CGPoint) -> Bool {
        guard pageIndex == currentPage,
            let hit = controller.deck.videoLinks(at: pageIndex).first(where: { $0.rectInPage.contains(pointInPage) })
        else { return false }
        if let active = link, active == hit, let player {
            // Blacked out: the video stays paused (it resumes with the audience screen).
            if controller.blackout { return true }
            pausedByBlackout = false
            if player.rate > 0 {
                player.pause()
            } else {
                if ended {
                    ended = false
                    player.seek(to: .zero)
                }
                player.play()
            }
            return true
        }
        stop()
        start(hit)
        return true
    }

    var qaState: [String: Any] {
        var state: [String: Any] = [
            "active": link != nil,
            "playing": (player?.rate ?? 0) > 0,
            "rate": Double(player?.rate ?? 0),
            "missing": missing,
            "layers": surfaces.filter { $0.container.superlayer != nil }.count,
            "error": lastError.map { $0 as Any } ?? NSNull(),
        ]
        state["currentTime"] = finite(player?.currentTime().seconds).map { $0 as Any } ?? NSNull()
        state["duration"] = finite(item?.duration.seconds).map { $0 as Any } ?? NSNull()
        state["url"] = (link?.url ?? badgeLink?.url).map { $0.path as Any } ?? NSNull()
        state["audienceLayerFrame"] = frameArray(surface(for: audienceView))
        state["presenterLayerFrame"] = frameArray(surface(for: presenterView))
        return state
    }

    func qaVideoRect(in view: SlideView) -> CGRect? {
        guard let surface = surface(for: view), surface.container.superlayer != nil, !view.blackedOut else { return nil }
        return surface.container.frame
    }

    func qaVideoFrame() async -> CGImage? {
        guard link != nil, let item else { return nil }
        let time = item.currentTime()
        if let output = videoOutput,
            let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        {
            let image = CIImage(cvPixelBuffer: buffer)
            if let cg = ciContext.createCGImage(image, from: image.extent) {
                lastQAFrame = cg
                return cg
            }
        }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let result = try? await generator.image(at: time) { return result.image }
        return lastQAFrame
    }

    // MARK: - PresentationObserver

    func presentationDidChange(_ state: PresentationState, change: PresentationChange) {
        if change.contains(.page) || change == .all { refreshHints() }
        if change.contains(.blackout), let player {
            // No sound over a black screen: pause while blacked out, resume afterwards.
            if state.blackout, player.rate > 0 {
                player.pause()
                pausedByBlackout = true
            } else if !state.blackout, pausedByBlackout {
                pausedByBlackout = false
                player.play()
            }
        }
    }

    // MARK: - Playback

    private static func fileExists(_ target: VideoLink) -> Bool {
        // Checked when needed, not at deck load: the file may have been copied in (or removed) since.
        FileManager.default.fileExists(atPath: target.url.path)
    }

    private static func isSupported(_ target: VideoLink) -> Bool {
        VideoLinkResolver.playableExtensions.contains(target.url.pathExtension.lowercased())
    }

    private static func isPlayable(_ target: VideoLink) -> Bool {
        fileExists(target) && isSupported(target)
    }

    private func start(_ target: VideoLink) {
        let exists = Self.fileExists(target)
        guard exists, Self.isSupported(target) else {
            Log.app.warning("Video missing or unsupported: \(target.url.path)")
            missing = true
            lastError = exists ? "unsupported" : "missing"
            showBadge("Video missing: \(target.url.lastPathComponent)", for: target)
            return
        }
        let item = AVPlayerItem(url: target.url)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause  // stay on the last frame
        if qaCaptureEnabled {
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(output)
            videoOutput = output
            lastQAFrame = nil
        }
        self.item = item
        self.player = player
        link = target
        ended = false
        lastError = nil
        missing = false

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let failed = observed.status == .failed
            let message = observed.error?.localizedDescription ?? "unknown error"
            let id = ObjectIdentifier(observed)
            guard failed else { return }
            // The hop to the main actor is asynchronous: ignore a failure of an item that is no longer current.
            Task { @MainActor [weak self] in
                guard let self, let current = self.item, ObjectIdentifier(current) == id else { return }
                self.playbackFailed(message)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended = true }
        }

        surfaces = [Surface(view: audienceView), Surface(view: presenterView)]
        for surface in surfaces {
            surface.playerLayer.player = player
            surface.view.overlayLayer.addSublayer(surface.container)
        }
        layoutAll()
        if controller.blackout {
            pausedByBlackout = true  // started while blacked out: stay silent until the blackout ends
        } else {
            player.play()
        }
    }

    private func playbackFailed(_ message: String) {
        guard let failedLink = link else { return }
        Log.app.warning("Video failed: \(failedLink.url.path): \(message)")
        teardownPlayback()
        lastError = message
        showBadge("Video failed: \(failedLink.url.lastPathComponent)", for: failedLink)
    }

    private func teardownPlayback() {
        player?.pause()
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        for surface in surfaces {
            surface.playerLayer.player = nil
            surface.container.removeFromSuperlayer()
        }
        surfaces = []
        player?.replaceCurrentItem(with: nil)
        player = nil
        item = nil
        videoOutput = nil
        link = nil
        ended = false
        pausedByBlackout = false
    }

    // MARK: - Layers

    private func surface(for view: SlideView) -> Surface? {
        surfaces.first { $0.view === view }
    }

    private func frameArray(_ surface: Surface?) -> Any {
        guard let surface, surface.container.superlayer != nil else { return NSNull() }
        let f = surface.container.frame
        return [f.minX, f.minY, f.width, f.height].map { Double($0) }
    }

    private func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    private func layoutAll() {
        withoutActions {
            if let link {
                for surface in surfaces {
                    surface.container.frame = surface.view.rectOnView(forPageRect: link.rectInPage)
                    surface.playerLayer.frame = surface.container.bounds
                    surface.playerLayer.contentsScale = surface.view.window?.backingScaleFactor ?? 2
                }
            }
            let scale = presenterView.window?.backingScaleFactor ?? 2
            for hint in hints {
                let rect = presenterView.rectOnView(forPageRect: hint.link.rectInPage)
                hint.layer.frame = rect
                hint.label.contentsScale = scale
                hint.label.frame = CGRect(x: 4, y: max(0, rect.height - 18), width: 38, height: 15)
            }
            if let badge, let badgeLink {
                placeBadge(badge, for: badgeLink)
            }
        }
    }

    /// Rebuilds the presenter-only "playable" markers for the current page.
    private func refreshHints() {
        for hint in hints { hint.layer.removeFromSuperlayer() }
        hints = controller.deck.videoLinks(at: currentPage).map { Hint(link: $0) }
        withoutActions {
            for hint in hints {
                if let container = surface(for: presenterView)?.container {
                    presenterView.overlayLayer.insertSublayer(hint.layer, below: container)
                } else {
                    presenterView.overlayLayer.addSublayer(hint.layer)
                }
            }
        }
        layoutAll()
    }

    private func showBadge(_ text: String, for target: VideoLink) {
        removeBadge()
        let layer = CATextLayer()
        layer.string = text
        layer.fontSize = 11
        layer.foregroundColor = NSColor.white.cgColor
        layer.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        layer.alignmentMode = .center
        layer.truncationMode = .end
        layer.cornerRadius = 3
        layer.contentsScale = presenterView.window?.backingScaleFactor ?? 2
        badge = layer
        badgeLink = target
        withoutActions {
            presenterView.overlayLayer.addSublayer(layer)
            placeBadge(layer, for: target)
        }
    }

    private func placeBadge(_ layer: CATextLayer, for target: VideoLink) {
        // Compact badge on the link rect's top-left corner (just above it when there is room), so it never
        // covers the link text in the middle.
        let rect = presenterView.rectOnView(forPageRect: target.rectInPage)
        let font = NSFont.systemFont(ofSize: layer.fontSize)
        let text = (layer.string as? String) ?? ""
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let height: CGFloat = 16
        let width = min(ceil(textWidth) + 12, max(presenterView.bounds.width - rect.minX, 40))
        let above = rect.maxY + 2 + height <= presenterView.bounds.height
        let y = above ? rect.maxY + 2 : rect.maxY - height
        layer.frame = CGRect(x: max(rect.minX, 0), y: y, width: width, height: height)
    }

    private func removeBadge() {
        badge?.removeFromSuperlayer()
        badge = nil
        badgeLink = nil
    }
}
