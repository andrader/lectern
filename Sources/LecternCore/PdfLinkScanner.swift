import CoreGraphics
import Foundation
import PDFKit

/// Finds link annotations in a PDF and turns video links into `VideoLink`s.
///
/// PDFKit objects are not thread-safe, so everything here is main-actor isolated.
///
/// Two passes:
/// 1. PDFKit: `PDFActionURL.url` of `/Link` annotations.
///    (Typst emits `/URI` actions whose string is the raw link text, e.g. `assets/demo.mp4`.)
/// 2. `CGPDFDocument` fallback: reads `/A` actions of type `/URI`, `/Launch` (`/F`, `/Win/F`)
///    and `/GoToR` (`/F`), because PDFKit has no public Launch action type (it reports
///    `PDFActionURL` with a nil url) and `PDFActionRemoteGoTo.url` can trap. Entries already
///    found by pass 1 (same page, same target, same rect) are not duplicated.
///    The fallback opens `pdfURL` from disk; `PDFDocument.dataRepresentation()` is only used
///    when that file does not exist, and PDFKit's re-serialisation drops Launch actions.
@MainActor
public enum PdfLinkScanner {
    /// All link annotations that carry a file/URI target, in page order.
    public static func rawLinks(from document: PDFDocument, pdfURL: URL) -> [RawLink] {
        var links = pdfKitLinks(from: document)
        for extra in coreGraphicsLinks(from: document, pdfURL: pdfURL) where !links.contains(where: { $0.isSameLink(as: extra) }) {
            links.append(extra)
        }
        return links.sorted { $0.page < $1.page }
    }

    /// Video links per 0-based page index. Missing files are included with `exists == false`;
    /// unsupported containers (webm/mkv), non-video targets and http(s) links are omitted.
    public static func videoLinks(
        from document: PDFDocument,
        pdfURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [Int: [VideoLink]] {
        var result: [Int: [VideoLink]] = [:]
        for link in rawLinks(from: document, pdfURL: pdfURL) {
            guard case let .video(url, exists) = VideoLinkResolver.resolve(raw: link.target, pdfURL: pdfURL, fileExists: fileExists) else {
                continue
            }
            result[link.page, default: []].append(
                VideoLink(page: link.page, rectInPage: link.bounds, url: url, exists: exists)
            )
        }
        return result
    }

    // MARK: - PDFKit pass

    private static func pdfKitLinks(from document: PDFDocument) -> [RawLink] {
        var links: [RawLink] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations {
                guard isLink(annotation) else { continue }
                if let target = target(of: annotation) {
                    links.append(RawLink(page: pageIndex, bounds: annotation.bounds, target: target))
                }
            }
        }
        return links
    }

    private static func isLink(_ annotation: PDFAnnotation) -> Bool {
        (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "Link"
    }

    private static func target(of annotation: PDFAnnotation) -> String? {
        if let action = annotation.action {
            // PDFKit maps /Launch to a PDFActionURL whose url is nil, and its
            // PDFActionRemoteGoTo.url is declared non-optional but is nil for some
            // files (reading it traps), so /GoToR and /Launch are left to the
            // CGPDFDocument pass below.
            if let urlAction = action as? PDFActionURL, let url = urlAction.url {
                return url.absoluteString
            }
            return nil
        }
        return annotation.url?.absoluteString
    }

    // MARK: - CGPDFDocument fallback

    private static func coreGraphicsLinks(from document: PDFDocument, pdfURL: URL) -> [RawLink] {
        guard let cgDocument = openCGDocument(document: document, pdfURL: pdfURL) else { return [] }
        var links: [RawLink] = []
        for pageNumber in 1...max(cgDocument.numberOfPages, 1) {
            guard let page = cgDocument.page(at: pageNumber), let pageDict = page.dictionary else { continue }
            var annots: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(pageDict, "Annots", &annots), let annotArray = annots else { continue }
            for i in 0..<CGPDFArrayGetCount(annotArray) {
                var annotDictRef: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annotArray, i, &annotDictRef), let annotDict = annotDictRef else { continue }
                guard name(in: annotDict, key: "Subtype") == "Link" else { continue }
                var actionRef: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(annotDict, "A", &actionRef), let action = actionRef else { continue }
                guard let target = actionTarget(action), let rect = rect(in: annotDict) else { continue }
                links.append(RawLink(page: pageNumber - 1, bounds: rect, target: target))
            }
        }
        return links
    }

    private static func openCGDocument(document: PDFDocument, pdfURL: URL) -> CGPDFDocument? {
        if FileManager.default.fileExists(atPath: pdfURL.path), let doc = CGPDFDocument(pdfURL as CFURL) {
            return doc
        }
        if let data = document.dataRepresentation(), let provider = CGDataProvider(data: data as CFData) {
            return CGPDFDocument(provider)
        }
        return nil
    }

    private static func actionTarget(_ action: CGPDFDictionaryRef) -> String? {
        switch name(in: action, key: "S") {
        case "URI":
            return string(in: action, key: "URI")
        case "Launch":
            if let file = fileSpec(in: action, key: "F") { return file }
            var winRef: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(action, "Win", &winRef), let win = winRef {
                return string(in: win, key: "F")
            }
            return nil
        case "GoToR":
            return fileSpec(in: action, key: "F")
        default:
            return nil
        }
    }

    /// A file specification is either a string or a dictionary with /UF, /F or /Unix.
    private static func fileSpec(in dict: CGPDFDictionaryRef, key: String) -> String? {
        if let s = string(in: dict, key: key) { return s }
        var specRef: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, key, &specRef), let spec = specRef else { return nil }
        for inner in ["UF", "F", "Unix"] {
            if let s = string(in: spec, key: inner) { return s }
        }
        return nil
    }

    private static func name(in dict: CGPDFDictionaryRef, key: String) -> String? {
        var ptr: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict, key, &ptr), let ptr else { return nil }
        return String(cString: ptr)
    }

    private static func string(in dict: CGPDFDictionaryRef, key: String) -> String? {
        var ref: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dict, key, &ref), let ref else { return nil }
        return CGPDFStringCopyTextString(ref) as String?
    }

    private static func rect(in dict: CGPDFDictionaryRef) -> CGRect? {
        var arrayRef: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dict, "Rect", &arrayRef), let array = arrayRef,
              CGPDFArrayGetCount(array) >= 4 else { return nil }
        var v = [CGPDFReal](repeating: 0, count: 4)
        for i in 0..<4 {
            var number: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, i, &number) else { return nil }
            v[i] = number
        }
        return CGRect(
            x: min(v[0], v[2]), y: min(v[1], v[3]),
            width: abs(v[2] - v[0]), height: abs(v[3] - v[1])
        )
    }
}

extension RawLink {
    fileprivate func isSameLink(as other: RawLink) -> Bool {
        guard page == other.page, target == other.target else { return false }
        let tolerance: CGFloat = 0.5
        return abs(bounds.minX - other.bounds.minX) < tolerance
            && abs(bounds.minY - other.bounds.minY) < tolerance
            && abs(bounds.width - other.bounds.width) < tolerance
            && abs(bounds.height - other.bounds.height) < tolerance
    }
}
