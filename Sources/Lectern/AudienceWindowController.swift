import AppKit

final class AudienceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The projector window: the slide aspect-fitted on black. Titled and resizable when windowed, a borderless
/// window covering the target screen when "full screen" (no Spaces, does not blank the presenter's display).
@MainActor
final class AudienceWindowController: NSObject, PresentationObserver, NSWindowDelegate {
    static let fullscreenLevel = NSWindow.Level.mainMenu + 1
    static let windowedStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    static let defaultSize = NSSize(width: 960, height: 600)

    let window: AudienceWindow
    let slideView: SlideView
    private unowned let controller: PresentationController
    private(set) var isFullscreen = false
    private var savedFrame: NSRect?

    init(controller: PresentationController) {
        self.controller = controller
        let deck = controller.deck
        slideView = SlideView(cache: controller.cache)
        slideView.pageGeometryProvider = { [unowned deck] in deck.pageGeometry(at: $0) }
        window = AudienceWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: Self.windowedStyle,
            backing: .buffered,
            defer: false
        )
        window.title = "Lectern - \(deck.title)"
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.contentView = slideView
        window.contentMinSize = NSSize(width: 320, height: 200)
        window.collectionBehavior = [.fullScreenAuxiliary]
        super.init()
        window.delegate = self

        slideView.onClick = { [unowned controller] page, point in
            controller.handleClick(pageIndex: page, pointInPage: point)
        }
        slideView.onDisplay = { [unowned controller] page in
            controller.audienceDidDisplay(page: page)
        }
    }

    func presentationDidChange(_ state: PresentationState, change: PresentationChange) {
        if change.contains(.blackout) || change == .all { slideView.blackedOut = state.blackout }
        if change.contains(.page) { slideView.setPage(state.current) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)  // closing either window is a quit request (confirmed while presenting)
        return false
    }

    func close() {
        slideView.detach()
        if isFullscreen { NSApp.presentationOptions = [] }
        window.delegate = nil
        window.close()
    }

    /// Runs `body` (a modal panel or alert) with the full-screen window below modal level, so the dialog is visible.
    func withWindowLowered<T>(_ body: () -> T) -> T {
        let wasFullscreen = isFullscreen
        if wasFullscreen { window.level = .normal }
        defer { if wasFullscreen, isFullscreen { window.level = Self.fullscreenLevel } }
        return body()
    }

    /// Hides the pointer until it moves (used on key presses while the audience window is full screen).
    func hideCursorIfFullscreen() {
        if isFullscreen { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    /// Covers `screen` with a borderless window. The frame it had before is remembered for `exitFullscreen`.
    func enterFullscreen(on screen: NSScreen) {
        if !isFullscreen { savedFrame = window.frame }
        isFullscreen = true
        window.styleMask = [.borderless]
        window.level = Self.fullscreenLevel
        window.setFrame(screen.frame, display: true)
        let isMenuBarScreen = screen == NSScreen.screens.first
        NSApp.presentationOptions = isMenuBarScreen ? [.hideDock, .hideMenuBar] : []
        window.orderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    /// Back to a titled window at the saved frame (or `fallback`).
    func exitFullscreen(fallback: NSRect) {
        guard isFullscreen else { return }
        isFullscreen = false
        NSApp.presentationOptions = []
        window.styleMask = Self.windowedStyle
        window.level = .normal
        window.title = "Lectern - \(controller.deck.title)"
        // A saved frame on a screen that is gone (projector unplugged) is useless: use the fallback.
        let usable = savedFrame.flatMap { saved in
            NSScreen.screens.contains { $0.visibleFrame.intersects(saved) } ? saved : nil
        }
        window.setFrame(usable ?? fallback, display: true)
        savedFrame = nil
        window.orderFront(nil)
    }
}
