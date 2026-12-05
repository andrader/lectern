import CoreGraphics
import Foundation
import PDFKit
import Testing

@testable import LecternCore

@MainActor
@Suite struct PdfAnnotationExtractorTests {
    /// Blank multi-page PDF (453.5x283.5 pt) built with CoreGraphics only.
    static func blankPDFData(pages: Int) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 453.5, height: 283.5)
        let consumer = CGDataConsumer(data: data)!
        let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        for _ in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    static func text(_ contents: String?, y: CGFloat, x: CGFloat = 10) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: CGRect(x: x, y: y, width: 20, height: 20), forType: .text, withProperties: nil)
        a.contents = contents
        return a
    }

    /// Writes the document to a temp file and reopens it, so contents must survive serialization.
    static func roundTrip(_ doc: PDFDocument) throws -> PDFDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-annot-\(UUID().uuidString).pdf")
        #expect(doc.write(to: url))
        let reopened = try #require(PDFDocument(url: url))
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        return reopened
    }

    @Test func extractsTextAnnotationsPerPage() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 3)))
        doc.page(at: 0)?.addAnnotation(Self.text("note on first", y: 100))
        doc.page(at: 2)?.addAnnotation(Self.text("note on third", y: 100))
        let notes = PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc))
        #expect(notes == [0: "note on first", 2: "note on third"])
    }

    @Test func ordersTopToBottomThenLeftToRight() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 1)))
        let page = try #require(doc.page(at: 0))
        page.addAnnotation(Self.text("bottom", y: 20))
        page.addAnnotation(Self.text("top right", y: 250, x: 200))
        page.addAnnotation(Self.text("top left", y: 250, x: 10))
        page.addAnnotation(Self.text("middle", y: 120))
        let notes = PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc))
        #expect(notes[0] == "top left\n\ntop right\n\nmiddle\n\nbottom")
    }

    @Test func preservesMultiParagraphUnicodeContents() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 1)))
        let s = "Primeiro parágrafo: ρ, β ✓\n\nSegundo parágrafo."
        doc.page(at: 0)?.addAnnotation(Self.text(s, y: 100))
        let notes = PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc))
        // PDF may normalise line endings; compare modulo CR.
        #expect(notes[0]?.replacingOccurrences(of: "\r", with: "\n") == s.replacingOccurrences(of: "\r", with: "\n"))
    }

    @Test func ignoresEmptyAndNonTextAnnotations() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 1)))
        let page = try #require(doc.page(at: 0))
        page.addAnnotation(Self.text("", y: 100))
        page.addAnnotation(Self.text("   \n", y: 120))
        page.addAnnotation(Self.text(nil, y: 140))
        let square = PDFAnnotation(bounds: CGRect(x: 0, y: 0, width: 30, height: 30), forType: .square, withProperties: nil)
        square.contents = "not a text note"
        page.addAnnotation(square)
        #expect(PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc)).isEmpty)
    }

    @Test func popupParentContentsAreUsedOnce() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 1)))
        let page = try #require(doc.page(at: 0))
        let a = Self.text("with popup", y: 100)
        page.addAnnotation(a)
        let popup = PDFAnnotation(bounds: CGRect(x: 50, y: 100, width: 150, height: 80), forType: .popup, withProperties: nil)
        a.popup = popup
        page.addAnnotation(popup)
        let notes = PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc))
        #expect(notes[0] == "with popup")
    }

    @Test func documentWithoutAnnotationsIsEmpty() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 2)))
        #expect(PdfAnnotationExtractor.textNotes(from: doc).isEmpty)
    }

    @Test func pdfPageLabelsHaveOneEntryPerPage() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 3)))
        let labels = PdfAnnotationExtractor.pdfPageLabels(from: doc)
        #expect(labels.count == 3)
        // Without a /PageLabels tree PDFKit reports the 1-based number (or nil); either way it is consistent.
        for (i, l) in labels.enumerated() { #expect(l == nil || l == String(i + 1)) }
    }

    @Test func extractorFeedsNotesProvider() throws {
        let doc = try #require(PDFDocument(data: Self.blankPDFData(pages: 3)))
        doc.page(at: 0)?.addAnnotation(Self.text("slide note", y: 100))
        let annotations = PdfAnnotationExtractor.textNotes(from: try Self.roundTrip(doc))
        let provider = NotesProvider.make(pdfpc: nil, annotationNotes: annotations, overlays: [0, 1, 0])
        #expect(provider.note(forPage: 0) == "slide note")
        #expect(provider.note(forPage: 1) == "slide note")
        #expect(provider.note(forPage: 2) == "")
    }
}
