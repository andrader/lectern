import CoreGraphics
import Foundation
import PDFKit

/// Finds link annotations in a PDF and turns video links into `VideoLink`s.
///
/// Links are read with `CGPDFDocument` only: it exposes the raw `/A` action of every `/Link` annotation
/// (`/URI`, `/Launch` with `/F` or `/Win/F`, `/GoToR` with `/F`) and does not normalise the target string.
/// (PDFKit is not used: it percent-encodes URI targets, reports `/Launch` as a `PDFActionURL` with a nil
/// url, and `PDFActionRemoteGoTo.url` can trap.) `CGPDFDocument` is read-only and not tied to the main
/// actor, so the `pdfURL` entry points can be called from any thread; the `PDFDocument` overloads exist for
/// source compatibility and are main-actor because `PDFDocument` is not `Sendable`.
public enum PdfLinkScanner {
    /// All link annotations that carry a file/URI target in the PDF at `pdfURL`, in page order.
    public static func rawLinks(pdfURL: URL) -> [RawLink] {
        guard let document = CGPDFDocument(pdfURL as CFURL) else { return [] }
        return rawLinks(cgDocument: document)
    }

    /// All link annotations of a PDF held in memory (immune to the file changing on disk).
    public static func rawLinks(data: Data) -> [RawLink] {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return [] }
        return rawLinks(cgDocument: document)
    }

    /// Video links of a PDF held in memory; `pdfURL` is only used to resolve relative link targets.
    public static func videoLinks(
        data: Data,
        pdfURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [Int: [VideoLink]] {
        videoLinks(resolving: rawLinks(data: data), pdfURL: pdfURL, fileExists: fileExists)
    }

    /// Same as `rawLinks(pdfURL:)`. Uses the file on disk; `PDFDocument.dataRepresentation()` is only used
    /// when that file does not exist (PDFKit's re-serialisation drops Launch actions).
    @MainActor
    public static func rawLinks(from document: PDFDocument, pdfURL: URL) -> [RawLink] {
        if FileManager.default.fileExists(atPath: pdfURL.path), let cg = CGPDFDocument(pdfURL as CFURL) {
            return rawLinks(cgDocument: cg)
        }
        if let data = document.dataRepresentation(), let provider = CGDataProvider(data: data as CFData),
            let cg = CGPDFDocument(provider)
        {
            return rawLinks(cgDocument: cg)
        }
        return []
    }

    /// Video links per 0-based page index. Missing files are included with `exists == false`;
    /// unsupported containers (webm/mkv), non-video targets and http(s) links are omitted.
    public static func videoLinks(
        pdfURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [Int: [VideoLink]] {
        videoLinks(resolving: rawLinks(pdfURL: pdfURL), pdfURL: pdfURL, fileExists: fileExists)
    }

    /// Convenience overload kept for callers that already hold a `PDFDocument`.
    @MainActor
    public static func videoLinks(
        from document: PDFDocument,
        pdfURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [Int: [VideoLink]] {
        videoLinks(resolving: rawLinks(from: document, pdfURL: pdfURL), pdfURL: pdfURL, fileExists: fileExists)
    }

    private static func videoLinks(
        resolving links: [RawLink],
        pdfURL: URL,
        fileExists: (URL) -> Bool
    ) -> [Int: [VideoLink]] {
        var result: [Int: [VideoLink]] = [:]
        for link in links {
            guard case let .video(url, exists) = VideoLinkResolver.resolve(raw: link.target, pdfURL: pdfURL, fileExists: fileExists) else {
                continue
            }
            result[link.page, default: []].append(
                VideoLink(page: link.page, rectInPage: link.bounds, url: url, exists: exists)
            )
        }
        return result
    }

    // MARK: - CGPDFDocument

    static func rawLinks(cgDocument: CGPDFDocument) -> [RawLink] {
        var links: [RawLink] = []
        guard cgDocument.numberOfPages > 0 else { return links }
        for pageNumber in 1...cgDocument.numberOfPages {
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
