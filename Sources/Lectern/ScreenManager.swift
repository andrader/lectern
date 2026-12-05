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
    /// Set by `f`; overrides the planner's full-screen decision until the next two-screen swap or a change of
    /// the number of screens.
    private var fullscreenOverride: Bool?
    private var lastScreenCount: Int?
    /// The planner's audience screen from the last `apply` (nil with fewer than two screens).
    private var audienceScreen: NSScreen?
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
        // A different display setup invalidates an `f` choice (it would e.g. cover the only screen after the
        // projector is unplugged), and `swapped` only means something with two or more displays.
        if pairs.count != lastScreenCount {
            fullscreenOverride = nil
            lastScreenCount = pairs.count
        }
        if pairs.count < 2 { swapped = false }
        let plan = ScreenPlanner.plan(screens: pairs.map(\.info), windowed: windowed, swapped: swapped)
        func screen(_ id: Int?) -> NSScreen? { pairs.first { $0.info.id == id }?.screen }
        let place = initial || replaceWindows
        let presenterScreen = screen(plan.presenterScreen) ?? NSScreen.screens.first

        if let presenterScreen, place || !presenterScreen.frame.intersects(presenter.window.frame) {
            position(presenter.window, size: PresenterWindowController.defaultSize, on: presenterScreen, offset: .zero)
        }

        audienceScreen = screen(plan.audienceScreen)
        if let audienceScreen {
            let wantFull = fullscreenOverride ?? plan.audienceFullscreen
            if wantFull {
                // Park the windowed frame on the audience screen first, so leaving full screen (`f`, or the
                // projector going away) restores a sensible frame instead of the window's creation origin.
                if !audience.isFullscreen && place {
                    position(audience.window, size: AudienceWindowController.defaultSize, on: audienceScreen, offset: .zero)
                }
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
                    audience.exitFullscreen(fallback: frame(size: AudienceWindowController.defaultSize, on: target, offset: CGPoint(x: 90, y: -70)))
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
        // Whole points, so placing a window on the same screen twice gives exactly the same frame.
        let width = min(size.width, visible.width * 0.95).rounded()
        let height = min(size.height, visible.height * 0.95).rounded()
        let x = (visible.midX - width / 2 + offset.x).rounded()
        let y = (visible.midY - height / 2 + offset.y).rounded()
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
            fullscreenOverride = nil
            swapped.toggle()
            apply(initial: false, replaceWindows: true)
        } else if !audience.isFullscreen {
            // Exchange positions only (window centres) and keep each window's own size, so a second `s`
            // restores both frames exactly even when one window is below the other's minimum size.
            var a = audience.window.frame
            var p = presenter.window.frame
            let aCentre = CGPoint(x: a.midX, y: a.midY)
            let pCentre = CGPoint(x: p.midX, y: p.midY)
            a.origin = CGPoint(x: pCentre.x - a.width / 2, y: pCentre.y - a.height / 2)
            p.origin = CGPoint(x: aCentre.x - p.width / 2, y: aCentre.y - p.height / 2)
            audience.window.setFrame(a, display: true)
            presenter.window.setFrame(p, display: true)
            swapped.toggle()
        }
    }

    /// `f`: toggles the audience window between full screen (on its current screen) and windowed.
    func toggleFullscreen() {
        if audience.isFullscreen {
            fullscreenOverride = false
            let screen = audienceScreen ?? audience.window.screen ?? NSScreen.screens.first
            audience.exitFullscreen(fallback: screen.map(defaultAudienceFrame(on:)) ?? NSRect(x: 100, y: 100, width: 960, height: 600))
        } else {
            fullscreenOverride = true
            // Re-enter on the planner's audience screen, never on the presenter's.
            if let screen = audienceScreen ?? audience.window.screen ?? NSScreen.screens.first {
                audience.enterFullscreen(on: screen)
            }
        }
    }
}
