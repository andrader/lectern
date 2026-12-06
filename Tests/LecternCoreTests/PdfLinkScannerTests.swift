import Foundation
import PDFKit
import Testing
@testable import LecternCore

// Typst link encoding (spike result, Typst 0.15.1, verified with PDFKit and CGPDFDocument):
//
//   `#link("assets/demo.mp4")[...]` produces a plain /Link annotation with a /URI action
//   (`/A << /S /URI /URI (assets/demo.mp4) >>`). Typst does NOT turn it into a /Launch or
//   /GoToR action, and it does not rewrite the string: the URI is the raw link text.
//
//   PDFKit exposes it as `PDFActionURL`, but `url` is a scheme-less relative URL:
//   `url.absoluteString == "assets/demo.mp4"`, `url.scheme == nil`, `url.path == "assets/demo.mp4"`.
//   Therefore the scanner must use `absoluteString`/the raw string and resolve it itself.
//
//   Per link form (see TestFixtures/linkforms/linkforms.typ):
//     assets/demo.mp4            -> absoluteString "assets/demo.mp4", scheme nil
//     ./assets/demo.mp4          -> "./assets/demo.mp4",              scheme nil
//     ../assets/demo.mp4         -> "../assets/demo.mp4",             scheme nil
//     assets/my%20demo.mp4       -> "assets/my%20demo.mp4",           path decoded by Foundation ("my demo")
//     file:assets/demo.mp4       -> "file:assets/demo.mp4",           scheme "file" but url.path == "" (opaque!)
//     file:///abs/demo.mp4       -> "file:///abs/demo.mp4",           scheme "file", path "/abs/demo.mp4"
//     https://example.com/x.mp4  -> unchanged, scheme "https"
//   So never rely on `url.path` for `file:` relative links: use the string.
//
//   Hand-built /Launch and /GoToR links (not produced by Typst): PDFKit reports /Launch as a
//   `PDFActionURL` with a nil url, and `PDFActionRemoteGoTo.url` traps on some files, so the
//   scanner reads those actions from CGPDFDocument instead (tests at the bottom).

@MainActor
@Suite("PdfLinkScanner")
struct PdfLinkScannerTests {
    private func document(_ url: URL) throws -> PDFDocument {
        try #require(PDFDocument(url: url))
    }

    @Test("rawLinks(data:) finds the same links as the file-based scan")
    func linksFromMemoryMatchTheFile() throws {
        let url = TestFixturePaths.deckPDF
        let data = try Data(contentsOf: url)
        #expect(PdfLinkScanner.rawLinks(data: data) == PdfLinkScanner.rawLinks(pdfURL: url))
        #expect(!PdfLinkScanner.videoLinks(data: data, pdfURL: url).isEmpty)
    }

    @Test("deck.pdf: Typst video link is found with a sizeable rect (about 60% of the text width)")
    func deckVideoLink() throws {
        let url = TestFixturePaths.deckPDF
        let doc = try document(url)
        let raws = PdfLinkScanner.rawLinks(from: doc, pdfURL: url)
        #expect(raws.count == 2)
        let demo = try #require(raws.first { $0.target == "assets/demo.mp4" })
        #expect(demo.page == 6)
        // Page 453.5 wide, margin 24 => 405.5 text width; box is 60% => ~243.3 pt wide, 150 pt high.
        #expect(abs(demo.bounds.width - 243.3) < 1.0)
        #expect(abs(demo.bounds.height - 150) < 1.0)
        #expect(demo.bounds.minX > 100 && demo.bounds.maxX < 353.5)
    }

    @Test("deck.pdf: video links per page, existing and missing")
    func deckVideoLinks() throws {
        let url = TestFixturePaths.deckPDF
        let links = PdfLinkScanner.videoLinks(from: try document(url), pdfURL: url)
        #expect(Set(links.keys) == [6, 7])

        let demo = try #require(links[6]?.first)
        #expect(links[6]?.count == 1)
        #expect(demo.exists)
        #expect(demo.url.standardizedFileURL == TestFixturePaths.demoVideo.standardizedFileURL)
        #expect(demo.page == 6)
        #expect(demo.rectInPage.width > 200)

        let missing = try #require(links[7]?.first)
        #expect(!missing.exists)
        #expect(missing.url.lastPathComponent == "missing.mp4")
    }

    @Test("deck.pdf: injected existence check is honoured")
    func fileExistsInjection() throws {
        let url = TestFixturePaths.deckPDF
        let links = PdfLinkScanner.videoLinks(from: try document(url), pdfURL: url) { _ in false }
        #expect(links[6]?.first?.exists == false)
    }

    @Test("linkforms.pdf: every form is extracted as the raw string; video forms resolve")
    func linkForms() throws {
        let url = TestFixturePaths.linkFormsPDF
        let doc = try document(url)
        let raws = PdfLinkScanner.rawLinks(from: doc, pdfURL: url)
        #expect(raws.count == 8)
        let byPage = Dictionary(uniqueKeysWithValues: raws.map { ($0.page, $0.target) })
        #expect(byPage[0] == "../assets/demo.mp4")
        #expect(byPage[1] == "file:../assets/demo.mp4")
        #expect(byPage[2] == "file:///nonexistent/lectern/demo.mp4")
        #expect(byPage[3] == "./../assets/demo.mp4")
        #expect(byPage[4] == "../assets/my%20demo.mp4")
        #expect(byPage[5] == "../assets/../assets/demo.mp4")
        #expect(byPage[6] == "https://example.com/demo.mp4")
        // Literal space stays literal (one link, not a PDFKit "%20" twin).
        #expect(byPage[7] == "../assets/my demo.mp4")

        let links = PdfLinkScanner.videoLinks(from: doc, pdfURL: url)
        // https is ignored; the other seven are videos, one link per page.
        #expect(Set(links.keys) == [0, 1, 2, 3, 4, 5, 7])
        #expect(links.values.allSatisfy { $0.count == 1 })
        #expect(links[7]?.first?.url.lastPathComponent == "my demo.mp4")
        let demo = TestFixturePaths.demoVideo.standardizedFileURL
        // Relative forms resolve against TestFixtures/linkforms/ (the PDF's directory); `../assets/demo.mp4`
        // from there is the real fixture video, for every form that points at it.
        for page in [0, 1, 3, 5] {
            #expect(links[page]?.first?.url.standardizedFileURL == demo, "page \(page)")
            #expect(links[page]?.first?.exists == true, "page \(page)")
        }
        #expect(links[4]?.first?.url.lastPathComponent == "my demo.mp4")
        #expect(links[4]?.first?.exists == false)
        // The absolute form is a fixed placeholder that does not exist.
        #expect(links[2]?.first?.url.path == "/nonexistent/lectern/demo.mp4")
        #expect(links[2]?.first?.exists == false)
    }

    @Test("pdfURL-only entry points work off the main actor's PDFDocument")
    func pdfURLOnlyAPI() {
        let url = TestFixturePaths.deckPDF
        #expect(PdfLinkScanner.rawLinks(pdfURL: url).count == 2)
        #expect(Set(PdfLinkScanner.videoLinks(pdfURL: url).keys) == [6, 7])
        #expect(PdfLinkScanner.rawLinks(pdfURL: url.appendingPathExtension("nope")).isEmpty)
    }

    @Test("a space in a hand-built URI path is reported once, literally")
    func spaceInURIIsNotDuplicated() throws {
        let pdfURL = try writeTemporaryPDF(makePDF(annotations: [
            "<< /Type /Annot /Subtype /Link /Rect [10 20 110 70] /A << /S /URI /URI (assets/my demo.mp4) >> >>",
        ]))
        let raws = PdfLinkScanner.rawLinks(pdfURL: pdfURL)
        #expect(raws.map(\.target) == ["assets/my demo.mp4"])
    }

    @Test("PDF without links yields no video links")
    func noLinks() throws {
        let url = try writeTemporaryPDF(makePDF(annotations: []))
        let doc = try document(url)
        #expect(PdfLinkScanner.rawLinks(from: doc, pdfURL: url).isEmpty)
        #expect(PdfLinkScanner.videoLinks(from: doc, pdfURL: url).isEmpty)
    }

    @Test("noted.pdf (a copy of deck.pdf plus Text annotations) keeps the video links")
    func notedKeepsLinks() throws {
        let url = TestFixturePaths.notedPDF
        let links = PdfLinkScanner.videoLinks(from: try document(url), pdfURL: url)
        #expect(Set(links.keys) == [6, 7])
    }

    private func writeTemporaryPDF(_ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lectern-scanner-tests", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).pdf")
        try data.write(to: url)
        return url
    }

    // MARK: - CGPDFDocument fallback (hand-built PDF with /Launch and /GoToR actions)

    /// Builds a one-page PDF with the given link annotation bodies.
    /// Each entry is the dictionary text for one annotation object.
    private func makePDF(annotations: [String]) -> Data {
        var objects: [String] = []
        objects.append("<< /Type /Catalog /Pages 2 0 R >>")
        objects.append("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
        let refs = annotations.indices.map { "\(4 + $0) 0 R" }.joined(separator: " ")
        objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] /Annots [\(refs)] >>")
        objects.append(contentsOf: annotations)

        var pdf = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (i, body) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(i + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xrefStart = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            pdf += String(format: "%010d 00000 n \n", offset)
        }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefStart)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    @Test("Launch and GoToR actions are found through the CGPDFDocument fallback")
    func launchAndGoToRFallback() throws {
        let data = makePDF(annotations: [
            "<< /Type /Annot /Subtype /Link /Rect [10 20 110 70] /A << /S /Launch /F (assets/launch.mp4) >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [120 20 220 70] /A << /S /GoToR /F (assets/remote.mov) /D [0 /Fit] >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [230 20 330 70] /A << /S /Launch /F << /Type /Filespec /F (assets/spec.m4v) /UF (assets/spec.m4v) >> >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [10 100 110 150] /A << /S /URI /URI (assets/uri.mp4) >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [120 100 220 150] /A << /S /Launch /F (assets/notes.txt) >> >>",
            "<< /Type /Annot /Subtype /Link /Rect [230 100 330 150] /A << /S /URI /URI (https://example.com/x.mp4) >> >>",
        ])
        let pdfURL = try writeTemporaryPDF(data)
        let doc = try document(pdfURL)
        let raws = PdfLinkScanner.rawLinks(from: doc, pdfURL: pdfURL)
        let targets = Set(raws.map(\.target))
        #expect(targets.contains("assets/launch.mp4"))
        #expect(targets.contains("assets/remote.mov"))
        #expect(targets.contains("assets/spec.m4v"))
        #expect(targets.contains("assets/uri.mp4"))
        // The URI link is seen by both passes but must not be duplicated.
        #expect(raws.filter { $0.target == "assets/uri.mp4" }.count == 1)

        let launch = try #require(raws.first { $0.target == "assets/launch.mp4" })
        #expect(launch.page == 0)
        #expect(launch.bounds == CGRect(x: 10, y: 20, width: 100, height: 50))

        let links = PdfLinkScanner.videoLinks(from: doc, pdfURL: pdfURL) { _ in true }
        let names = Set((links[0] ?? []).map { $0.url.lastPathComponent })
        #expect(names == ["launch.mp4", "remote.mov", "spec.m4v", "uri.mp4"])
        let assetsDir = pdfURL.deletingLastPathComponent().appendingPathComponent("assets").standardizedFileURL.path
        #expect((links[0] ?? []).allSatisfy { $0.url.deletingLastPathComponent().path == assetsDir })
    }

    @Test("reversed /Rect corners are normalised")
    func reversedRect() throws {
        let data = makePDF(annotations: [
            "<< /Type /Annot /Subtype /Link /Rect [110 70 10 20] /A << /S /Launch /F (a.mp4) >> >>",
        ])
        let pdfURL = try writeTemporaryPDF(data)
        let doc = try document(pdfURL)
        let raws = PdfLinkScanner.rawLinks(from: doc, pdfURL: pdfURL)
        let launch = try #require(raws.first { $0.target == "a.mp4" })
        #expect(launch.bounds == CGRect(x: 10, y: 20, width: 100, height: 50))
    }
}
