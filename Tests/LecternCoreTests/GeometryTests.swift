import CoreGraphics
import Testing
import LecternCore

struct GeometryTests {
    private let page = CGSize(width: 453.5, height: 283.5) // 16:10-ish deck page

    private func expectClose(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 0.001, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(a.minX - b.minX) < accuracy, sourceLocation: sourceLocation)
        #expect(abs(a.minY - b.minY) < accuracy, sourceLocation: sourceLocation)
        #expect(abs(a.width - b.width) < accuracy, sourceLocation: sourceLocation)
        #expect(abs(a.height - b.height) < accuracy, sourceLocation: sourceLocation)
    }

    @Test func fitIntoWider16by9View() {
        // 16:10 content in 1920x1080: height-limited, pillarboxed left/right.
        let r = Geometry.fitRect(content: CGSize(width: 1600, height: 1000), in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        expectClose(r, CGRect(x: 96, y: 0, width: 1728, height: 1080))
    }

    @Test func fitInto4by3View() {
        // 16:10 content in 1024x768: width-limited, letterboxed top/bottom.
        let r = Geometry.fitRect(content: CGSize(width: 1600, height: 1000), in: CGRect(x: 0, y: 0, width: 1024, height: 768))
        expectClose(r, CGRect(x: 0, y: 64, width: 1024, height: 640))
    }

    @Test func fitRealDeckPage() {
        let r = Geometry.fitRect(content: page, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(abs(r.height - 1080) < 0.001)
        #expect(abs(r.width / r.height - page.width / page.height) < 1e-9)
        #expect(abs(r.midX - 960) < 0.001)
    }

    @Test func fitExactAspectFillsBounds() {
        let b = CGRect(x: 0, y: 0, width: 800, height: 500)
        expectClose(Geometry.fitRect(content: CGSize(width: 1600, height: 1000), in: b), b)
    }

    @Test func fitRespectsBoundsOrigin() {
        let r = Geometry.fitRect(content: CGSize(width: 100, height: 100), in: CGRect(x: 10, y: 20, width: 300, height: 100))
        expectClose(r, CGRect(x: 110, y: 20, width: 100, height: 100))
    }

    @Test func fitScalesUp() {
        let r = Geometry.fitRect(content: CGSize(width: 10, height: 5), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        expectClose(r, CGRect(x: 0, y: 25, width: 100, height: 50))
    }

    @Test func fitDegenerateInputs() {
        #expect(Geometry.fitRect(content: .zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
        #expect(Geometry.fitRect(content: CGSize(width: 1, height: 1), in: .zero) == .zero)
        #expect(Geometry.fitRect(content: CGSize(width: -1, height: 1), in: CGRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
    }

    @Test func rectOnViewBottomLeftOrigin() {
        let fit = Geometry.fitRect(content: page, in: CGRect(x: 0, y: 0, width: 1024, height: 768))
        let scale = fit.width / page.width
        let r = Geometry.rectOnView(
            pageRect: CGRect(x: 100, y: 50, width: 200, height: 40),
            pageSize: page,
            viewFit: fit
        )
        expectClose(r, CGRect(x: fit.minX + 100 * scale, y: fit.minY + 50 * scale, width: 200 * scale, height: 40 * scale))
    }

    @Test func rectOnViewWholePageIsFit() {
        let fit = CGRect(x: 144, y: 0, width: 1728, height: 1080)
        let r = Geometry.rectOnView(pageRect: CGRect(origin: .zero, size: page), pageSize: page, viewFit: fit)
        expectClose(r, fit)
    }

    @Test func rectOnViewFlipped() {
        let fit = CGRect(x: 0, y: 0, width: 453.5, height: 283.5) // scale 1
        // Rect 10 pt above the page bottom, 20 pt tall: in a top-left view its top is at 283.5 - 30.
        let r = Geometry.rectOnView(
            pageRect: CGRect(x: 5, y: 10, width: 50, height: 20),
            pageSize: page,
            viewFit: fit,
            flipped: true
        )
        expectClose(r, CGRect(x: 5, y: 253.5, width: 50, height: 20))
    }

    @Test func rectOnViewTopOfPageFlippedIsAtViewTop() {
        let fit = CGRect(x: 0, y: 100, width: 453.5, height: 283.5)
        let r = Geometry.rectOnView(
            pageRect: CGRect(x: 0, y: 263.5, width: 10, height: 20),
            pageSize: page,
            viewFit: fit,
            flipped: true
        )
        #expect(abs(r.minY - 100) < 0.001)
    }

    @Test func rectOnViewZeroPageSize() {
        #expect(Geometry.rectOnView(pageRect: CGRect(x: 1, y: 1, width: 1, height: 1), pageSize: .zero, viewFit: .zero) == .zero)
    }

    @Test func rectOnViewHonoursPageBoxOrigin() {
        // MediaBox [100 50 500 350]: 400x300 box with a non-zero origin.
        let bounds = CGRect(x: 100, y: 50, width: 400, height: 300)
        let fit = CGRect(x: 0, y: 0, width: 800, height: 600) // scale 2
        // Whole box maps to the whole fit.
        expectClose(Geometry.rectOnView(pageRect: bounds, pageBounds: bounds, viewFit: fit), fit)
        // A rect at the box's bottom-left corner lands at the fit's origin.
        let r = Geometry.rectOnView(pageRect: CGRect(x: 110, y: 60, width: 50, height: 20), pageBounds: bounds, viewFit: fit)
        expectClose(r, CGRect(x: 20, y: 20, width: 100, height: 40))
        // Flipped: rect touching the box top sits at the view top.
        let top = Geometry.rectOnView(
            pageRect: CGRect(x: 100, y: 330, width: 10, height: 20), pageBounds: bounds, viewFit: fit, flipped: true)
        #expect(abs(top.minY) < 0.001)
        // The size-based variant is the zero-origin special case.
        let a = Geometry.rectOnView(pageRect: CGRect(x: 5, y: 6, width: 7, height: 8), pageSize: page, viewFit: fit)
        let b = Geometry.rectOnView(
            pageRect: CGRect(x: 5, y: 6, width: 7, height: 8), pageBounds: CGRect(origin: .zero, size: page), viewFit: fit)
        expectClose(a, b)
    }

    @Test func pagePointInvertsRectOnViewWithOrigin() throws {
        let bounds = CGRect(x: 100, y: 50, width: 400, height: 300)
        let fit = CGRect(x: 40, y: 10, width: 800, height: 600)
        let viewRect = Geometry.rectOnView(pageRect: CGRect(x: 200, y: 100, width: 40, height: 30), pageBounds: bounds, viewFit: fit)
        let p = try #require(Geometry.pagePoint(forViewPoint: CGPoint(x: viewRect.minX, y: viewRect.minY), pageBounds: bounds, viewFit: fit))
        #expect(abs(p.x - 200) < 0.001 && abs(p.y - 100) < 0.001)
        #expect(Geometry.pagePoint(forViewPoint: CGPoint(x: 0, y: 0), pageBounds: bounds, viewFit: fit) == nil)
        #expect(Geometry.pagePoint(forViewPoint: CGPoint(x: 50, y: 50), pageBounds: .zero, viewFit: fit) == nil)
    }

    @Test func pageGeometryNormalisesRotation() {
        let box = CGRect(x: 0, y: 0, width: 400, height: 300)
        #expect(PageGeometry(cropBox: box, rotation: 450).rotation == 90)
        #expect(PageGeometry(cropBox: box, rotation: -90).rotation == 270)
        #expect(PageGeometry(cropBox: box, rotation: 90).displaySize == CGSize(width: 300, height: 400))
        #expect(PageGeometry(cropBox: box, rotation: 180).displaySize == CGSize(width: 400, height: 300))
    }

    @Test func rotatedRectOnViewFollowsClockwiseRotation() {
        // 400x300 page (origin 100,50), link in the bottom-left corner of the unrotated page.
        let box = CGRect(x: 100, y: 50, width: 400, height: 300)
        let link = CGRect(x: 100, y: 50, width: 40, height: 30)
        let fit = CGRect(x: 0, y: 0, width: 300, height: 400) // displayed rotated, scale 1
        // 90 clockwise: bottom-left goes to top-left.
        expectClose(
            Geometry.rectOnView(pageRect: link, geometry: PageGeometry(cropBox: box, rotation: 90), viewFit: fit),
            CGRect(x: 0, y: 360, width: 30, height: 40))
        // 270 clockwise: bottom-left goes to bottom-right.
        expectClose(
            Geometry.rectOnView(pageRect: link, geometry: PageGeometry(cropBox: box, rotation: 270), viewFit: fit),
            CGRect(x: 270, y: 0, width: 30, height: 40))
        // 180: bottom-left goes to top-right.
        let fit180 = CGRect(x: 0, y: 0, width: 400, height: 300)
        expectClose(
            Geometry.rectOnView(pageRect: link, geometry: PageGeometry(cropBox: box, rotation: 180), viewFit: fit180),
            CGRect(x: 360, y: 270, width: 40, height: 30))
    }

    @Test func rotatedPagePointInvertsRectOnView() throws {
        let box = CGRect(x: 100, y: 50, width: 400, height: 300)
        let link = CGRect(x: 220, y: 120, width: 60, height: 40)
        for rotation in [0, 90, 180, 270] {
            let g = PageGeometry(cropBox: box, rotation: rotation)
            let fit = CGRect(origin: CGPoint(x: 12, y: 7), size: g.displaySize)
            let rect = Geometry.rectOnView(pageRect: link, geometry: g, viewFit: fit)
            let p = try #require(Geometry.pagePoint(forViewPoint: CGPoint(x: rect.midX, y: rect.midY), geometry: g, viewFit: fit))
            #expect(abs(p.x - link.midX) < 0.001 && abs(p.y - link.midY) < 0.001, "rotation \(rotation)")
            #expect(Geometry.pagePoint(forViewPoint: CGPoint(x: -5, y: -5), geometry: g, viewFit: fit) == nil)
        }
    }

    @Test func pixelSizeRetina() {
        #expect(Geometry.pixelSize(forViewSize: CGSize(width: 960, height: 600), scale: 2) == CGSize(width: 1920, height: 1200))
    }

    @Test func pixelSizeRounds() {
        #expect(Geometry.pixelSize(forViewSize: CGSize(width: 100.4, height: 50.6), scale: 1) == CGSize(width: 100, height: 51))
    }

    @Test func pixelSizeCapsLongEdgePreservingAspect() {
        let s = Geometry.pixelSize(forViewSize: CGSize(width: 3840, height: 2400), scale: 2)
        #expect(s.width == 4096)
        #expect(s.height == 2560)
        let tall = Geometry.pixelSize(forViewSize: CGSize(width: 1000, height: 5000), scale: 2, maxLongEdge: 4000)
        #expect(tall == CGSize(width: 800, height: 4000))
    }

    @Test func pixelSizeDegenerate() {
        #expect(Geometry.pixelSize(forViewSize: .zero, scale: 2) == .zero)
        #expect(Geometry.pixelSize(forViewSize: CGSize(width: 10, height: 10), scale: 0) == .zero)
        #expect(Geometry.pixelSize(forViewSize: CGSize(width: 0.1, height: 0.1), scale: 1) == CGSize(width: 1, height: 1))
    }
}
