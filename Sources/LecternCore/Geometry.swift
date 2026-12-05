import CoreGraphics
import Foundation

public enum Geometry {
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
