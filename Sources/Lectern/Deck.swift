import CoreGraphics
import Foundation
import LecternCore
import PDFKit

enum DeckError: Error, CustomStringConvertible {
    case cannotOpen(URL)
    case locked(URL)
    case empty(URL)
    case incomplete(URL)
    case sidecarInvalid(URL)

    var description: String {
        switch self {
        case .cannotOpen(let url): "Cannot open \(url.path) as a PDF document."
        case .locked(let url): "\(url.lastPathComponent) is password protected."
        case .empty(let url): "\(url.lastPathComponent) has no pages."
        case .incomplete(let url): "\(url.lastPathComponent) looks incomplete (no %%EOF at the end); still being written?"
        case .sidecarInvalid(let url):
            "\(PdfpcDocument.sidecarURL(forPDF: url).lastPathComponent) cannot be read or parsed; still being written?"
        }
    }
}

/// Everything known about the opened PDF. PDFKit objects are only touched at load time and on the main actor.
///
/// The PDF is read into memory once (`data`): the page document, the link scan and the renderers are all built
/// from those bytes, so overwriting the file on disk while presenting cannot affect what is shown.
@MainActor
final class Deck {
    let url: URL
    /// The PDF's bytes as read at load time.
    let data: Data
    /// What the PDF and its pdfpc file looked like (on disk) just before they were read.
    let loadedState: DeckFilesState
    /// The pdfpc sidecar's bytes (nil when absent or unusable).
    let sidecarData: Data?
    let pageCount: Int
    let pdfpc: PdfpcDocument?
    let labels: PageLabelProvider
    let notes: NotesProvider
    let overlayMap: OverlayMap
    let videoLinks: [Int: [VideoLink]]
    /// Links that jump to another page of this PDF, per 0-based page.
    let internalLinks: [Int: [InternalLink]]
    /// Crop box (absolute, unrotated page space) and rotation per page.
    let pageGeometries: [PageGeometry]

    var title: String { url.deletingPathExtension().lastPathComponent }

    /// `requireComplete` (used by reloads) rejects data without a trailing `%%EOF`: a PDF that is still being
    /// written can open with only some of its pages.
    init(url: URL, requireComplete: Bool = false) throws {
        let state = DeckFilesState.capture(pdf: url)  // before reading, so a later change is noticed
        guard let bytes = try? Data(contentsOf: url) else { throw DeckError.cannotOpen(url) }
        if requireComplete, !PDFCompleteness.looksComplete(bytes) { throw DeckError.incomplete(url) }
        guard let document = PDFDocument(data: bytes) else { throw DeckError.cannotOpen(url) }
        if document.isLocked, !document.unlock(withPassword: "") { throw DeckError.locked(url) }
        guard document.pageCount > 0 else { throw DeckError.empty(url) }
        self.url = url
        data = bytes
        loadedState = state
        let count = document.pageCount
        pageCount = count

        let sidecarRead = PdfpcDocument.read(forPDF: url)
        if !ReloadPolicy.acceptsSidecar(sidecarRead, isReload: requireComplete) { throw DeckError.sidecarInvalid(url) }
        var sidecarDoc: PdfpcDocument?
        if case .loaded(let doc, let raw) = sidecarRead {
            sidecarDoc = doc
            sidecarData = raw
        } else {
            sidecarData = nil
        }
        let sidecar = sidecarDoc?.restricted(toPageCount: count)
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
        videoLinks = PdfLinkScanner.videoLinks(data: bytes, pdfURL: url)
        internalLinks = InternalLinks.scan(document)
        pageGeometries = (0..<count).map { index in
            guard let page = document.page(at: index) else { return Self.fallbackGeometry }
            return PageGeometry(cropBox: page.bounds(for: .cropBox), rotation: page.rotation)
        }
    }

    private static let fallbackGeometry = PageGeometry(cropBox: CGRect(x: 0, y: 0, width: 4, height: 3))

    func pageGeometry(at index: Int) -> PageGeometry {
        pageGeometries.indices.contains(index) ? pageGeometries[index] : Self.fallbackGeometry
    }

    func videoLinks(at index: Int) -> [VideoLink] { videoLinks[index] ?? [] }

    /// The page an internal link under `point` (absolute page space) of page `index` jumps to.
    func internalLinkTarget(at index: Int, point: CGPoint) -> Int? {
        InternalLinks.target(at: point, in: internalLinks[index] ?? [])
    }
}
