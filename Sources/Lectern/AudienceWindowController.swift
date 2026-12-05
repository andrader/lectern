import AppKit

final class AudienceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The projector window: the slide aspect-fitted on black. Titled and resizable when windowed, a borderless
/// window covering the target screen when "full screen" (no Spaces, does not blank the presenter's display).
@MainActor
final class AudienceWindowController: PresentationObserver {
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
        slideView.pageBoxProvider = { [unowned deck] in deck.pageBox(at: $0) }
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

    func close() {
        slideView.detach()
        if isFullscreen { NSApp.presentationOptions = [] }
        window.close()
    }

    /// Covers `screen` with a borderless window.
    func enterFullscreen(on screen: NSScreen) {
        if !isFullscreen { savedFrame = window.frame }
        isFullscreen = true
        window.styleMask = [.borderless]
        window.level = .mainMenu + 1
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
        window.setFrame(savedFrame ?? fallback, display: true)
        savedFrame = nil
        window.orderFront(nil)
    }
}
