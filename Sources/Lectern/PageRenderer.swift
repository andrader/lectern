import CoreGraphics
import Foundation
import LecternCore

/// Pixel dimensions of the box a page is rendered into (the page is aspect-fitted inside it).
struct PixelSize: Hashable, Sendable {
    var width: Int
    var height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init(_ size: CGSize) {
        self.init(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    var isEmpty: Bool { width <= 0 || height <= 0 }
}

/// An immutable rendered page. `CGImage` is immutable once created, so crossing isolation is safe.
struct RenderedPage: @unchecked Sendable {
    let image: CGImage
    var byteCount: Int { image.bytesPerRow * image.height }
}

/// Renders pages from its own `CGPDFDocument`, never shared with the main-thread `PDFDocument`.
actor PageRenderer {
    private let document: CGPDFDocument?

    /// Built from the PDF's bytes, not its file, so the file can change on disk while this renderer lives.
    init(data: Data) {
        let doc = CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }
        if let doc, doc.isEncrypted, !doc.isUnlocked {
            _ = doc.unlockWithPassword("")
        }
        document = doc
    }

    /// Renders 0-based `index` aspect-fitted into `bounds`. The returned image has exactly the fitted size
    /// (no letterbox pixels), on an opaque white background (transparent PDFs stay readable).
    func render(page index: Int, bounds: PixelSize) -> RenderedPage? {
        guard !bounds.isEmpty, let document, let page = document.page(at: index + 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        let rotated = abs(Int(page.rotationAngle)) % 180 == 90
        let natural = CGSize(width: rotated ? box.height : box.width, height: rotated ? box.width : box.height)
        let fit = Geometry.fitRect(
            content: natural,
            in: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        )
        let width = max(1, Int(fit.width.rounded()))
        let height = max(1, Int(fit.height.rounded()))

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
        else { return nil }

        let target = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(target)
        // Map the crop box (taking /Rotate into account) onto the bitmap.
        context.scaleBy(x: CGFloat(width) / natural.width, y: CGFloat(height) / natural.height)
        let angle = ((Int(page.rotationAngle) % 360) + 360) % 360
        let upright: CGAffineTransform
        switch angle {
        case 90:
            upright = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -box.minY, ty: box.maxX)
        case 180:
            upright = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.maxX, ty: box.maxY)
        case 270:
            upright = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.maxY, ty: -box.minX)
        default:
            upright = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        }
        context.concatenate(upright)
        context.clip(to: box)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return RenderedPage(image: image)
    }
}
