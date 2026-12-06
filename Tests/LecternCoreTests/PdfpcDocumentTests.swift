import CoreGraphics
import Foundation
import Testing

@testable import LecternCore

@Suite struct PdfpcDocumentTests {
    /// Structure copied from the real deck's main.pdfpc (pages 0, 10, 11, 51, 52 only).
    static let realShaped = """
        {"pdfpcFormat":2,"disableMarkdown":false,"pages":[{"idx":0,"label":"1","overlay":0,"forcedOverlay":false,"hidden":false},{"idx":10,"label":"11","overlay":0,"forcedOverlay":false,"hidden":false,"note":"Why replace the log-likelihood: the MLE minimizes the sum of deviances , and a misclassified point far from the boundary has a deviance that grows without bound.\\n\\nWhy it still works: bounding ρ alone would bias the estimate, because E[ρ(D)] is no longer minimized at the true β."},{"idx":11,"label":"12","overlay":0,"forcedOverlay":false,"hidden":false},{"idx":51,"label":"52","overlay":0,"forcedOverlay":false,"hidden":false},{"idx":52,"label":"52","overlay":0,"forcedOverlay":false,"hidden":false}]}
        """

    @Test func parsesRealShapedLiteral() throws {
        let doc = try #require(PdfpcDocument.parse(data: Data((Self.realShaped + "\n").utf8)))
        #expect(doc.format == 2)
        #expect(doc.disableMarkdown == false)
        #expect(doc.pages.count == 5)
        #expect(doc.pages[0]?.label == "1")
        #expect(doc.pages[0]?.note == nil)
        let note = try #require(doc.pages[10]?.note)
        #expect(note.hasPrefix("Why replace the log-likelihood"))
        #expect(note.contains("\n\nWhy it still works"))
        #expect(doc.pages[51]?.label == "52")
        #expect(doc.pages[52]?.label == "52")
        #expect(doc.pages[52]?.overlay == 0)
        #expect(doc.pages[52]?.hidden == false)
    }

    /// The real deck's PDF; override with the `LECTERN_REAL_DECK` environment variable.
    static let realDeckPDF = ProcessInfo.processInfo.environment["LECTERN_REAL_DECK"]
        ?? "/Users/rubens/projects/masters/thesis/defense/main.pdf"
    static var realDeckSidecar: String { PdfpcDocument.sidecarURL(forPDF: URL(fileURLWithPath: realDeckPDF)).path }

    /// Skipped (reported as skipped, not silently passed) when the real deck is not on this machine.
    @Test(.enabled(if: FileManager.default.isReadableFile(atPath: PdfpcDocumentTests.realDeckSidecar)))
    func loadsRealFileIfPresent() throws {
        let url = URL(fileURLWithPath: Self.realDeckSidecar)
        let data = try Data(contentsOf: url)
        #expect(data.count > 1000)
        // The deck is still being edited, so check its shape, not fixed page numbers.
        let doc = try #require(PdfpcDocument.parse(data: data))
        let pdf = URL(fileURLWithPath: Self.realDeckPDF)
        let pageCount = try #require(CGPDFDocument(pdf as CFURL)?.numberOfPages)
        #expect(pageCount > 0)
        #expect(doc.pages.count == pageCount)
        #expect(PdfpcDocument.load(forPDF: pdf)?.pages.count == pageCount)
        #expect(doc.pages.values.contains { ($0.note ?? "").isEmpty == false })
        let overlays = PdfpcDocument.derivedOverlays(of: doc, pageCount: pageCount)
        #expect(overlays.count == pageCount)
        for index in 1..<pageCount {
            guard let label = doc.pages[index]?.label, !label.isEmpty,
                  doc.pages[index - 1]?.label == label else { continue }
            #expect(overlays[index] >= 1, "page \(index) repeats label \(label)")
        }
    }

    @Test func toleratesBOMAndTrailingNewline() {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data((Self.realShaped + "\n\n").utf8))
        #expect(PdfpcDocument.parse(data: data)?.pages.count == 5)
    }

    @Test func ignoresUnknownKeysAndParsesOptionalOnes() throws {
        let json = """
            {"pdfpcFormat":2,"disableMarkdown":true,"duration":25.5,"endTime":"14:30","lastMinutes":5,
             "noteFontSize":18,"savedSlide":7,"defaultTransition":{"type":"fade"},"whatever":[1,2],
             "pages":[{"idx":1,"label":"a","overlay":2,"forcedOverlay":true,"hidden":true,"extra":1}]}
            """
        let doc = try #require(PdfpcDocument.parse(data: Data(json.utf8)))
        #expect(doc.disableMarkdown)
        #expect(doc.duration == 25.5)
        #expect(doc.endTime == "14:30")
        #expect(doc.lastMinutes == 5)
        #expect(doc.noteFontSize == 18)
        #expect(doc.savedSlide == 7)
        #expect(doc.pages[1] == PdfpcPage(idx: 1, label: "a", overlay: 2, forcedOverlay: true, hidden: true, note: nil))
    }

    @Test func defaultsWhenKeysMissing() throws {
        let doc = try #require(PdfpcDocument.parse(data: Data("{}".utf8)))
        #expect(doc.format == 2)
        #expect(doc.disableMarkdown == false)
        #expect(doc.pages.isEmpty)
        #expect(doc.duration == nil)
        let doc2 = try #require(PdfpcDocument.parse(data: Data(#"{"pages":[{"idx":3}]}"#.utf8)))
        #expect(doc2.pages[3] == PdfpcPage(idx: 3))
    }

    @Test func wrongTypesFallBackToDefaults() throws {
        let json = """
            {"pdfpcFormat":"two","disableMarkdown":"yes","duration":"long","pages":[
              {"idx":0,"label":5,"overlay":"x","forcedOverlay":1,"hidden":"no","note":42},
              "not an object", 7, null,
              {"idx":"3","label":"c"},
              {"idx":1.5,"label":"frac"},
              {"idx":true,"label":"bool"},
              {"idx":2,"label":"ok","overlay":-4}
            ]}
            """
        let doc = try #require(PdfpcDocument.parse(data: Data(json.utf8)))
        #expect(doc.format == 2)
        #expect(doc.disableMarkdown == false)
        #expect(doc.duration == nil)
        #expect(doc.pages[0] == PdfpcPage(idx: 0))
        #expect(doc.pages[2]?.label == "ok")
        #expect(doc.pages[2]?.overlay == 0)
        // Entries with an unusable idx are dropped.
        #expect(Set(doc.pages.keys) == [0, 2])
    }

    @Test func invalidInputGivesNil() {
        #expect(PdfpcDocument.parse(data: Data()) == nil)
        #expect(PdfpcDocument.parse(data: Data([0xEF, 0xBB, 0xBF])) == nil)
        #expect(PdfpcDocument.parse(data: Data("   \n".utf8)) == nil)
        #expect(PdfpcDocument.parse(data: Data("{not json".utf8)) == nil)
        #expect(PdfpcDocument.parse(data: Data("[1,2,3]".utf8)) == nil)
        #expect(PdfpcDocument.parse(data: Data("\"str\"".utf8)) == nil)
        #expect(PdfpcDocument.parse(data: Data("null".utf8)) == nil)
    }

    @Test func pagesWithoutIdxUseArrayPosition() throws {
        let json = #"{"pages":[{"label":"a"},{"label":"b"},{"idx":5,"label":"e"},{"label":"d"}]}"#
        let doc = try #require(PdfpcDocument.parse(data: Data(json.utf8)))
        #expect(doc.pages[0]?.label == "a")
        #expect(doc.pages[1]?.label == "b")
        #expect(doc.pages[5]?.label == "e")
        #expect(doc.pages[3]?.label == "d")
    }

    @Test func negativeIdxDropped() throws {
        let doc = try #require(PdfpcDocument.parse(data: Data(#"{"pages":[{"idx":-1},{"idx":0}]}"#.utf8)))
        #expect(Set(doc.pages.keys) == [0])
    }

    @Test func outOfRangeIdxIgnoredWhenRestricted() throws {
        let doc = try #require(PdfpcDocument.parse(data: Data(Self.realShaped.utf8)))
        let r = doc.restricted(toPageCount: 12)
        #expect(Set(r.pages.keys) == [0, 10, 11])
        #expect(r.page(at: 51) == nil)
        #expect(doc.restricted(toPageCount: 0).pages.isEmpty)
    }

    @Test func sidecarURLReplacesExtension() {
        #expect(
            PdfpcDocument.sidecarURL(forPDF: URL(fileURLWithPath: "/a/b/deck.pdf")).path == "/a/b/deck.pdfpc")
        #expect(
            PdfpcDocument.sidecarURL(forPDF: URL(fileURLWithPath: "/a/b/my.deck.PDF")).path == "/a/b/my.deck.pdfpc")
    }

    @Test func loadHandlesMissingEmptyAndValidFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lectern-pdfpc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = dir.appendingPathComponent("deck.pdf")
        #expect(PdfpcDocument.load(forPDF: pdf) == nil)
        let side = PdfpcDocument.sidecarURL(forPDF: pdf)
        try Data().write(to: side)
        #expect(PdfpcDocument.load(forPDF: pdf) == nil)
        try Data(Self.realShaped.utf8).write(to: side)
        #expect(PdfpcDocument.load(forPDF: pdf)?.pages.count == 5)
        try FileManager.default.removeItem(at: dir)
    }

    // MARK: - Derived overlays (S1)

    /// Real Touying shape: overlay 0 everywhere, build pages marked only by a repeated label (idx 51 and 52 both "52").
    private static func touyingShaped() -> PdfpcDocument {
        var doc = PdfpcDocument()
        for idx in 49...54 {
            let label = idx == 52 ? "52" : String(idx + 1)
            doc.pages[idx] = PdfpcPage(idx: idx, label: label, overlay: 0)
        }
        return doc
    }

    @Test func repeatedLabelMarksOverlayPage() {
        let overlays = PdfpcDocument.derivedOverlays(of: Self.touyingShaped(), pageCount: 55)
        #expect(overlays.count == 55)
        #expect(overlays[50] == 0)
        #expect(overlays[51] == 0)
        #expect(overlays[52] == 1)
        #expect(overlays[53] == 0)
        #expect(overlays.filter { $0 > 0 }.count == 1)
    }

    @Test func derivedOverlaysFeedOverlayMapAndNotes() {
        var doc = Self.touyingShaped()
        doc.pages[51]?.note = "note for 52"
        let overlays = PdfpcDocument.derivedOverlays(of: doc, pageCount: 55)
        let map = OverlayMap(overlays: overlays)
        #expect(map.nextLogical(after: 50) == 51)
        #expect(map.logicalSlideStart(of: 52) == 51)
        #expect(map.previousLogical(before: 52) == 50)
        #expect(map.nextLogical(after: 51) == 53)
        let notes = NotesProvider.make(pdfpc: doc, annotationNotes: [:], overlays: overlays)
        #expect(notes.note(forPage: 52) == "note for 52")
    }

    @Test func runOfRepeatedLabelsCountsUpAndDeclaredOverlayWins() {
        var doc = PdfpcDocument()
        let labels = ["1", "2", "2", "2", "3", "3", ""]
        for (i, l) in labels.enumerated() { doc.pages[i] = PdfpcPage(idx: i, label: l, overlay: 0) }
        doc.pages[5]?.overlay = 4
        #expect(PdfpcDocument.derivedOverlays(of: doc, pageCount: 7) == [0, 0, 1, 2, 0, 4, 0])
    }

    @Test func emptyLabelsAndMissingSidecarGiveZeros() {
        var doc = PdfpcDocument()
        doc.pages[0] = PdfpcPage(idx: 0, label: "")
        doc.pages[1] = PdfpcPage(idx: 1, label: "")
        #expect(PdfpcDocument.derivedOverlays(of: doc, pageCount: 3) == [0, 0, 0])
        #expect(PdfpcDocument.derivedOverlays(of: nil, pageCount: 3) == [0, 0, 0])
        #expect(PdfpcDocument.derivedOverlays(of: nil, pageCount: 0).isEmpty)
    }
}
