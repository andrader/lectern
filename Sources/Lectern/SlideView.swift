import AppKit
import LecternCore

/// Runs `body` with implicit Core Animation actions disabled (layer frame changes must not animate).
func withoutActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

/// Layer-backed view showing one page, aspect-fitted on black.
///
/// Rendering: the pixel size is `bounds * backingScaleFactor`; the matching image comes from the
/// `RenderCache`. While it is pending (page change, resize) the previous image stays on screen, so
/// there is never a white flash. Resizes are debounced (80 ms) before a new render is requested.
///
/// Video hooks: `overlayLayer` sits above the slide and covers the whole view; use `rectOnView(forPageRect:)`
/// to place things on it, `onLayout` to re-place them, and `onClick` to receive clicks in page space.
@MainActor
final class SlideView: NSView {
    private let cache: RenderCache
    private let slideLayer = CALayer()
    /// Container above the slide for video layers; same frame as the view's bounds.
    let overlayLayer = CALayer()

    /// Crop box and rotation of a page.
    var pageGeometryProvider: ((Int) -> PageGeometry)?
    /// Click inside the slide: page index and the point in page space (absolute PDF coordinates).
    var onClick: ((Int, CGPoint) -> Void)?
    /// Called after the slide/overlay frames were recomputed.
    var onLayout: (() -> Void)?
    /// Called when an image for `page` became visible.
    var onDisplay: ((Int) -> Void)?

    private(set) var pageIndex: Int?
    private(set) var currentImage: CGImage?
    /// True when the image on screen has exactly the size last requested for the current page.
    private(set) var showsExactImage = false
    private var requestedKey: RenderCache.Key?
    private var resizeTask: Task<Void, Never>?

    var blackedOut = false {
        didSet {
            guard blackedOut != oldValue else { return }
            withoutActions {
                slideLayer.isHidden = blackedOut
                overlayLayer.isHidden = blackedOut
            }
        }
    }

    /// Shows the slide dimmed (the presenter's own view while the audience is blacked out).
    var dimmed = false {
        didSet {
            guard dimmed != oldValue else { return }
            withoutActions {
                slideLayer.opacity = dimmed ? Self.dimmedOpacity : 1
                overlayLayer.opacity = dimmed ? Self.dimmedOpacity : 1
            }
        }
    }

    static let dimmedOpacity: Float = 0.4

    init(cache: RenderCache) {
        self.cache = cache
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(slideLayer)
        layer?.addSublayer(overlayLayer)
        slideLayer.contentsGravity = .resize
        slideLayer.minificationFilter = .trilinear
        slideLayer.magnificationFilter = .linear
        slideLayer.backgroundColor = NSColor.white.cgColor
        slideLayer.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Unregisters this view from the cache (call before discarding the view).
    func detach() {
        resizeTask?.cancel()
        resizeTask = nil
        onClick = nil
        onLayout = nil
        onDisplay = nil
        pageGeometryProvider = nil
        requestedKey = nil
        cache.setSize(nil, forOwner: self)  // also drops this owner's waiters
    }

    // MARK: - Geometry

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.black.cgColor
    }

    private var pageGeometry: PageGeometry? {
        guard let pageIndex, let geometry = pageGeometryProvider?(pageIndex), geometry.isValid else { return nil }
        return geometry
    }

    /// Where the (rotated) page is drawn in this view (letterboxed).
    var fitRect: CGRect {
        guard let geometry = pageGeometry else { return .zero }
        return Geometry.fitRect(content: geometry.displaySize, in: bounds)
    }

    /// Converts a rect in absolute unrotated page space (e.g. a link annotation's bounds) into view
    /// coordinates, honouring /Rotate.
    func rectOnView(forPageRect rect: CGRect) -> CGRect {
        guard let geometry = pageGeometry else { return .zero }
        return Geometry.rectOnView(pageRect: rect, geometry: geometry, viewFit: fitRect)
    }

    /// Converts a view point into absolute unrotated page space (honouring /Rotate); nil outside the slide.
    func pagePoint(forViewPoint point: CGPoint) -> CGPoint? {
        guard let geometry = pageGeometry else { return nil }
        return Geometry.pagePoint(forViewPoint: point, geometry: geometry, viewFit: fitRect)
    }

    private func updateFrames() {
        withoutActions {
            slideLayer.frame = backingAlignedRect(fitRect, options: .alignAllEdgesNearest)
            overlayLayer.frame = bounds
        }
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.screens.first?.backingScaleFactor ?? 2
    }

    private var targetPixelSize: PixelSize {
        PixelSize(Geometry.pixelSize(forViewSize: bounds.size, scale: backingScale))
    }

    // MARK: - Page

    func setPage(_ index: Int?) {
        pageIndex = index
        if index == nil {
            withoutActions {
                slideLayer.contents = nil
                slideLayer.isHidden = true
            }
            currentImage = nil
            showsExactImage = false
            requestedKey = nil
            return
        }
        updateFrames()
        refreshNow()
    }

    /// Re-requests the image for the current page at the current pixel size.
    func refreshNow() {
        resizeTask?.cancel()
        resizeTask = nil
        updateFrames()
        guard let page = pageIndex else { return }
        let size = targetPixelSize
        guard !size.isEmpty else { return }
        cache.setSize(size, forOwner: self)
        let key = RenderCache.Key(page: page, size: size)
        requestedKey = key
        if let image = cache.image(page: page, size: size) {
            show(image, page: page, exact: true)
            return
        }
        showsExactImage = false
        if let fallback = cache.fallbackImage(page: page) {
            show(fallback, page: page, exact: false)
        }
        cache.request(page: page, size: size, owner: self) { [weak self] image in
            guard let self, self.requestedKey == key, let image else { return }
            self.show(image, page: page, exact: true)
        }
    }

    private func show(_ image: CGImage, page: Int, exact: Bool) {
        withoutActions {
            slideLayer.contents = image
            slideLayer.isHidden = blackedOut
        }
        currentImage = image
        showsExactImage = exact
        onDisplay?(page)
    }

    private func scheduleRefresh() {
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    // MARK: - AppKit hooks

    override func layout() {
        super.layout()
        updateFrames()
        onLayout?()
        if let pageIndex, targetPixelSize != requestedKey?.size || requestedKey?.page != pageIndex {
            scheduleRefresh()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = backingScale
        slideLayer.contentsScale = scale
        overlayLayer.contentsScale = scale
        if pageIndex != nil { scheduleRefresh() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, pageIndex != nil { refreshNow() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let pageIndex, let pagePoint = pagePoint(forViewPoint: point) {
            onClick?(pageIndex, pagePoint)
        }
    }
}
