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
    public static func rectOnView(
        pageRect: CGRect,
        pageSize: CGSize,
        viewFit: CGRect,
        flipped: Bool = false
    ) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0 else { return .zero }
        let sx = viewFit.width / pageSize.width
        let sy = viewFit.height / pageSize.height
        let x = viewFit.minX + pageRect.minX * sx
        let y: CGFloat
        if flipped {
            y = viewFit.minY + (pageSize.height - pageRect.maxY) * sy
        } else {
            y = viewFit.minY + pageRect.minY * sy
        }
        return CGRect(x: x, y: y, width: pageRect.width * sx, height: pageRect.height * sy)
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
