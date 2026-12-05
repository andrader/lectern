import CoreGraphics
import Foundation

/// A page's crop box in absolute (unrotated) PDF space plus its `/Rotate` value (clockwise degrees).
/// Link and annotation rects live in the unrotated space; the page is displayed rotated.
public struct PageGeometry: Equatable, Sendable {
    public var cropBox: CGRect
    /// Normalised to 0, 90, 180 or 270.
    public var rotation: Int

    public init(cropBox: CGRect, rotation: Int = 0) {
        self.cropBox = cropBox
        let quarter = ((rotation / 90) % 4 + 4) % 4
        self.rotation = quarter * 90
    }

    /// Size of the page as displayed (width and height swapped for 90/270).
    public var displaySize: CGSize {
        rotation % 180 == 0 ? cropBox.size : CGSize(width: cropBox.height, height: cropBox.width)
    }

    public var isValid: Bool { cropBox.width > 0 && cropBox.height > 0 }
}

public enum Geometry {
    /// Maps a point in absolute unrotated page space to unit coordinates (0...1, bottom-left origin) of the
    /// displayed (rotated) page.
    static func displayUnit(forPagePoint p: CGPoint, geometry g: PageGeometry) -> CGPoint {
        let nx = (p.x - g.cropBox.minX) / g.cropBox.width
        let ny = (p.y - g.cropBox.minY) / g.cropBox.height
        switch g.rotation {
        case 90: return CGPoint(x: ny, y: 1 - nx)
        case 180: return CGPoint(x: 1 - nx, y: 1 - ny)
        case 270: return CGPoint(x: 1 - ny, y: nx)
        default: return CGPoint(x: nx, y: ny)
        }
    }

    /// Inverse of `displayUnit(forPagePoint:geometry:)`.
    static func pagePoint(forDisplayUnit q: CGPoint, geometry g: PageGeometry) -> CGPoint {
        let nx: CGFloat
        let ny: CGFloat
        switch g.rotation {
        case 90: (nx, ny) = (1 - q.y, q.x)
        case 180: (nx, ny) = (1 - q.x, 1 - q.y)
        case 270: (nx, ny) = (q.y, 1 - q.x)
        default: (nx, ny) = (q.x, q.y)
        }
        return CGPoint(x: g.cropBox.minX + nx * g.cropBox.width, y: g.cropBox.minY + ny * g.cropBox.height)
    }

    /// Rotation-aware `rectOnView`: `pageRect` is in absolute unrotated page space, the result is where it
    /// appears in a view that shows the rotated page letterboxed in `viewFit` (bottom-left origin).
    public static func rectOnView(pageRect: CGRect, geometry: PageGeometry, viewFit: CGRect) -> CGRect {
        guard geometry.isValid else { return .zero }
        let a = displayUnit(forPagePoint: CGPoint(x: pageRect.minX, y: pageRect.minY), geometry: geometry)
        let b = displayUnit(forPagePoint: CGPoint(x: pageRect.maxX, y: pageRect.maxY), geometry: geometry)
        let minU = min(a.x, b.x), maxU = max(a.x, b.x)
        let minV = min(a.y, b.y), maxV = max(a.y, b.y)
        return CGRect(
            x: viewFit.minX + minU * viewFit.width,
            y: viewFit.minY + minV * viewFit.height,
            width: (maxU - minU) * viewFit.width,
            height: (maxV - minV) * viewFit.height
        )
    }

    /// Rotation-aware inverse of `rectOnView` for a point: view point to absolute unrotated page space, nil
    /// outside `viewFit` or for degenerate geometry.
    public static func pagePoint(forViewPoint point: CGPoint, geometry: PageGeometry, viewFit: CGRect) -> CGPoint? {
        guard geometry.isValid, viewFit.width > 0, viewFit.height > 0, viewFit.contains(point) else { return nil }
        let unit = CGPoint(x: (point.x - viewFit.minX) / viewFit.width, y: (point.y - viewFit.minY) / viewFit.height)
        return pagePoint(forDisplayUnit: unit, geometry: geometry)
    }

    /// Aspect-fit `content` into `bounds`, centred (letterbox / pillarbox). Returns `.zero` for a
    /// degenerate content size or empty bounds.
    public static func fitRect(content: CGSize, in bounds: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, bounds.width > 0, bounds.height > 0 else {
            return .zero
        }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(
            x: bounds.minX + (bounds.width - size.width) / 2,
            y: bounds.minY + (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Maps a rect in PDF page coordinates (origin bottom-left, points) onto the view, given the
    /// letterboxed rect `viewFit` that the page occupies in the view. The result uses a bottom-left
    /// origin unless `flipped` is true (top-left origin view).
    ///
    /// Assumes the page box starts at (0, 0); use `rectOnView(pageRect:pageBounds:viewFit:flipped:)` for
    /// pages whose media/crop box has a non-zero origin.
    public static func rectOnView(
        pageRect: CGRect,
        pageSize: CGSize,
        viewFit: CGRect,
        flipped: Bool = false
    ) -> CGRect {
        rectOnView(
            pageRect: pageRect,
            pageBounds: CGRect(origin: .zero, size: pageSize),
            viewFit: viewFit,
            flipped: flipped
        )
    }

    /// Like `rectOnView(pageRect:pageSize:viewFit:flipped:)` but `pageBounds` is the page box in the same
    /// (absolute PDF) coordinates as `pageRect`, so a box such as `[100 50 500 350]` is honoured:
    /// the box origin is subtracted before scaling.
    public static func rectOnView(
        pageRect: CGRect,
        pageBounds: CGRect,
        viewFit: CGRect,
        flipped: Bool = false
    ) -> CGRect {
        guard pageBounds.width > 0, pageBounds.height > 0 else { return .zero }
        let sx = viewFit.width / pageBounds.width
        let sy = viewFit.height / pageBounds.height
        let x = viewFit.minX + (pageRect.minX - pageBounds.minX) * sx
        let y: CGFloat
        if flipped {
            y = viewFit.minY + (pageBounds.maxY - pageRect.maxY) * sy
        } else {
            y = viewFit.minY + (pageRect.minY - pageBounds.minY) * sy
        }
        return CGRect(x: x, y: y, width: pageRect.width * sx, height: pageRect.height * sy)
    }

    /// Inverse of `rectOnView` for a point (bottom-left origin view): a view point to absolute page
    /// coordinates, or nil when the point is outside `viewFit` or the geometry is degenerate.
    public static func pagePoint(
        forViewPoint point: CGPoint,
        pageBounds: CGRect,
        viewFit: CGRect
    ) -> CGPoint? {
        guard pageBounds.width > 0, pageBounds.height > 0,
            viewFit.width > 0, viewFit.height > 0, viewFit.contains(point)
        else { return nil }
        return CGPoint(
            x: pageBounds.minX + (point.x - viewFit.minX) / viewFit.width * pageBounds.width,
            y: pageBounds.minY + (point.y - viewFit.minY) / viewFit.height * pageBounds.height
        )
    }

    /// Backing-store pixel size for a view size at `scale`, rounded to whole pixels, with the long edge
    /// capped at `maxLongEdge` (aspect preserved). Minimum 1x1; zero/negative input gives `.zero`.
    public static func pixelSize(
        forViewSize size: CGSize,
        scale: CGFloat,
        maxLongEdge: CGFloat = 4096
    ) -> CGSize {
        guard size.width > 0, size.height > 0, scale > 0 else { return .zero }
        var w = size.width * scale
        var h = size.height * scale
        let longEdge = max(w, h)
        if maxLongEdge > 0, longEdge > maxLongEdge {
            let k = maxLongEdge / longEdge
            w *= k
            h *= k
        }
        return CGSize(width: max(1, w.rounded()), height: max(1, h.rounded()))
    }
}
