import Foundation
import PDFKit

/// Reads data out of a `PDFDocument`. PDFKit objects are not thread-safe: call on the main thread only.
public enum PdfAnnotationExtractor {
    /// Text of Text annotations (and of the parents of Popup annotations) per 0-based page,
    /// ordered top to bottom (then left to right) and joined by a blank line. Pages without notes are absent.
    public static func textNotes(from document: PDFDocument) -> [Int: String] {
        var result: [Int: String] = [:]
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            var found: [(bounds: CGRect, text: String)] = []
            var seen = Set<String>()
            func add(_ annotation: PDFAnnotation) {
                guard let text = annotation.contents,
                    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return }
                let b = annotation.bounds
                let key = "\(b.origin.x.rounded()),\(b.origin.y.rounded())|\(text)"
                guard seen.insert(key).inserted else { return }
                found.append((b, text))
            }
            for annotation in page.annotations {
                switch subtype(of: annotation) {
                case "Text":
                    add(annotation)
                case "Popup":
                    if let parent = annotation.value(forAnnotationKey: .parent) as? PDFAnnotation {
                        add(parent)
                    }
                default:
                    break
                }
            }
            guard !found.isEmpty else { continue }
            found.sort {
                $0.bounds.maxY != $1.bounds.maxY ? $0.bounds.maxY > $1.bounds.maxY : $0.bounds.minX < $1.bounds.minX
            }
            result[pageIndex] = found.map(\.text).joined(separator: "\n\n")
        }
        return result
    }

    /// `PDFPage.label` of every page (nil where the PDF defines no label).
    public static func pdfPageLabels(from document: PDFDocument) -> [String?] {
        (0..<document.pageCount).map { document.page(at: $0)?.label }
    }

    private static func subtype(of annotation: PDFAnnotation) -> String {
        let raw = (annotation.value(forAnnotationKey: .subtype) as? String) ?? annotation.type ?? ""
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }
}
