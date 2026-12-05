import CoreGraphics
import Foundation
import LecternCore
import PDFKit

enum DeckError: Error, CustomStringConvertible {
    case cannotOpen(URL)
    case locked(URL)
    case empty(URL)

    var description: String {
        switch self {
        case .cannotOpen(let url): "Cannot open \(url.path) as a PDF document."
        case .locked(let url): "\(url.lastPathComponent) is password protected."
        case .empty(let url): "\(url.lastPathComponent) has no pages."
        }
    }
}

/// Everything known about the opened PDF. PDFKit objects are only touched at load time and on the main actor.
@MainActor
final class Deck {
    let url: URL
    let document: PDFDocument
    let pageCount: Int
    let pdfpc: PdfpcDocument?
    let labels: PageLabelProvider
    let notes: NotesProvider
    let overlayMap: OverlayMap
    let videoLinks: [Int: [VideoLink]]
    /// Crop box per page (absolute page space), size adjusted for page rotation.
    let pageBoxes: [CGRect]

    var title: String { url.deletingPathExtension().lastPathComponent }

    init(url: URL) throws {
        guard let document = PDFDocument(url: url) else { throw DeckError.cannotOpen(url) }
        if document.isLocked, !document.unlock(withPassword: "") { throw DeckError.locked(url) }
        guard document.pageCount > 0 else { throw DeckError.empty(url) }
        self.url = url
        self.document = document
        let count = document.pageCount
        pageCount = count

        let sidecar = PdfpcDocument.load(forPDF: url)?.restricted(toPageCount: count)
        pdfpc = sidecar
        labels = PageLabelProvider(
            pageCount: count,
            pdfpc: sidecar,
            pdfLabels: PdfAnnotationExtractor.pdfPageLabels(from: document)
        )
        let overlays = PdfpcDocument.derivedOverlays(of: sidecar, pageCount: count)
        let hidden = (0..<count).map { sidecar?.pages[$0]?.hidden ?? false }
        overlayMap = OverlayMap(overlays: overlays, hidden: hidden)
        notes = NotesProvider.make(
            pdfpc: sidecar,
            annotationNotes: PdfAnnotationExtractor.textNotes(from: document),
            overlays: overlays
        )
        videoLinks = PdfLinkScanner.videoLinks(from: document, pdfURL: url)
        pageBoxes = (0..<count).map { index in
            guard let page = document.page(at: index) else { return CGRect(x: 0, y: 0, width: 4, height: 3) }
            var box = page.bounds(for: .cropBox)
            if page.rotation % 180 != 0 { box.size = CGSize(width: box.height, height: box.width) }
            return box
        }
    }

    func pageBox(at index: Int) -> CGRect {
        pageBoxes.indices.contains(index) ? pageBoxes[index] : CGRect(x: 0, y: 0, width: 4, height: 3)
    }

    func videoLinks(at index: Int) -> [VideoLink] { videoLinks[index] ?? [] }
}
