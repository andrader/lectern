import AppKit
import LecternCore

/// Applies `ScreenPlanner` decisions to the two windows and handles `s` (swap) and `f` (full screen).
@MainActor
final class ScreenManager {
    private unowned let controller: PresentationController
    private unowned let audience: AudienceWindowController
    private unowned let presenter: PresenterWindowController
    private let windowed: Bool
    private(set) var swapped = false
    /// Set by `f`; overrides the planner's full-screen decision until the next swap.
    private var fullscreenOverride: Bool?
    private var observer: NSObjectProtocol?

    init(
        controller: PresentationController,
        audience: AudienceWindowController,
        presenter: PresenterWindowController,
        windowed: Bool
    ) {
        self.controller = controller
        self.audience = audience
        self.presenter = presenter
        self.windowed = windowed
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(initial: false) }
        }
    }

    func invalidate() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    // MARK: - Planning

    /// `isMain` is the menu-bar screen (`NSScreen.screens.first`), not the key-window screen (`NSScreen.main`).
    private func screenPairs() -> [(info: ScreenInfo, screen: NSScreen)] {
        NSScreen.screens.enumerated().map { index, screen in
            (ScreenInfo(id: index, frame: screen.frame, isMain: index == 0), screen)
        }
    }

    func apply(initial: Bool, replaceWindows: Bool = false) {
        let pairs = screenPairs()
        let plan = ScreenPlanner.plan(screens: pairs.map(\.info), windowed: windowed, swapped: swapped)
        func screen(_ id: Int?) -> NSScreen? { pairs.first { $0.info.id == id }?.screen }
        let place = initial || replaceWindows
        let presenterScreen = screen(plan.presenterScreen) ?? NSScreen.screens.first

        if let presenterScreen, place || !presenterScreen.frame.intersects(presenter.window.frame) {
            position(presenter.window, size: PresenterWindowController.defaultSize, on: presenterScreen, offset: .zero)
        }

        if let audienceScreen = screen(plan.audienceScreen) {
            let wantFull = fullscreenOverride ?? plan.audienceFullscreen
            if wantFull {
                audience.enterFullscreen(on: audienceScreen)
            } else {
                audience.exitFullscreen(fallback: defaultAudienceFrame(on: audienceScreen))
                if place { position(audience.window, size: AudienceWindowController.defaultSize, on: audienceScreen, offset: .zero) }
            }
        } else {
            // One (or no) screen: two normal windows unless the user asked for full screen with `f`.
            if fullscreenOverride == true, let target = presenterScreen {
                audience.enterFullscreen(on: target)
            } else {
                if audience.isFullscreen, let target = presenterScreen {
                    audience.exitFullscreen(fallback: defaultAudienceFrame(on: target))
                }
                if place, let target = presenterScreen {
                    position(audience.window, size: AudienceWindowController.defaultSize, on: target, offset: CGPoint(x: 90, y: -70))
                }
            }
        }
    }

    private func defaultAudienceFrame(on screen: NSScreen) -> NSRect {
        frame(size: AudienceWindowController.defaultSize, on: screen, offset: .zero)
    }

    private func frame(size: NSSize, on screen: NSScreen, offset: CGPoint) -> NSRect {
        let visible = screen.visibleFrame
        let width = min(size.width, visible.width * 0.95)
        let height = min(size.height, visible.height * 0.95)
        let x = visible.midX - width / 2 + offset.x
        let y = visible.midY - height / 2 + offset.y
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func position(_ window: NSWindow, size: NSSize, on screen: NSScreen, offset: CGPoint) {
        guard !(window === audience.window && audience.isFullscreen) else { return }
        window.setFrame(frame(size: size, on: screen, offset: offset), display: true)
    }

    // MARK: - Commands

    /// `s`: exchange audience and presenter displays. With one screen the two windows swap frames.
    func swap() {
        if NSScreen.screens.count >= 2 {
            swapped.toggle()
            apply(initial: false, replaceWindows: true)
        } else if !audience.isFullscreen {
            let a = audience.window.frame
            let p = presenter.window.frame
            audience.window.setFrame(p, display: true)
            presenter.window.setFrame(a, display: true)
            swapped.toggle()
        }
    }

    /// `f`: toggles the audience window between full screen (on its current screen) and windowed.
    func toggleFullscreen() {
        if audience.isFullscreen {
            fullscreenOverride = false
            let screen = audience.window.screen ?? NSScreen.screens.first
            audience.exitFullscreen(fallback: screen.map(defaultAudienceFrame(on:)) ?? NSRect(x: 100, y: 100, width: 960, height: 600))
        } else {
            fullscreenOverride = true
            if let screen = audience.window.screen ?? NSScreen.screens.first {
                audience.enterFullscreen(on: screen)
            }
        }
    }
}
