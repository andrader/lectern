import Foundation
import PDFKit
import Testing
@testable import LecternCore

@MainActor
@Suite("InternalLinks")
struct InternalLinksTests {
    /// Three 400x300 pages. Page 1 carries the annotations given; the catalog has an old-style /Dests entry
    /// `(back)` pointing at page 1.
    private func makePDF(page1Annotations: [String]) -> Data {
        var objects: [String] = []
        // 1 catalog, 2 pages, 3..5 pages, 6.. annotations
        objects.append("<< /Type /Catalog /Pages 2 0 R /Dests << /back [3 0 R /XYZ 0 300 0] >> >>")
        objects.append("<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>")
        let refs = page1Annotations.indices.map { "\(6 + $0) 0 R" }.joined(separator: " ")
        objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] /Annots [\(refs)] >>")
        objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] >>")
        objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] >>")
        objects.append(contentsOf: page1Annotations)

        var pdf = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (i, body) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(i + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xrefStart = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefStart)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    private let annotations = [
        // explicit destination to page 3
        "<< /Type /Annot /Subtype /Link /Rect [10 20 110 70] /Border [0 0 0] /A << /S /GoTo /D [5 0 R /XYZ 0 300 0] >> >>",
        // named destination (old-style /Dests) back to page 1
        "<< /Type /Annot /Subtype /Link /Rect [120 20 220 70] /Border [0 0 0] /A << /S /GoTo /D /back >> >>",
        // /Dest straight on the annotation, to page 2
        "<< /Type /Annot /Subtype /Link /Rect [230 20 330 70] /Border [0 0 0] /Dest [4 0 R /Fit] >>",
        // external link: not an internal link
        "<< /Type /Annot /Subtype /Link /Rect [10 100 110 150] /Border [0 0 0] /A << /S /URI /URI (https://example.com) >> >>",
        // named action
        "<< /Type /Annot /Subtype /Link /Rect [120 100 220 150] /Border [0 0 0] /A << /S /Named /N /LastPage >> >>",
    ]

    private func scan() throws -> [Int: [InternalLink]] {
        let doc = try #require(PDFDocument(data: makePDF(page1Annotations: annotations)))
        return InternalLinks.scan(doc)
    }

    @Test("GoTo (explicit and named destinations), /Dest and Named actions resolve to target pages; URIs do not")
    func resolvesTargets() throws {
        let links = try scan()
        #expect(Set(links.keys) == [0])
        let byOrigin = Dictionary(
            uniqueKeysWithValues: links[0]!.map { ("\(Int($0.bounds.minX)),\(Int($0.bounds.minY))", $0.targetPage) })
        #expect(byOrigin == ["10,20": 2, "120,20": 0, "230,20": 1, "120,100": 2])
    }

    @Test("a click inside a link rect gives its target page; outside gives nil")
    func hitTest() throws {
        let links = try scan()[0] ?? []
        #expect(InternalLinks.target(at: CGPoint(x: 50, y: 40), in: links) == 2)
        #expect(InternalLinks.target(at: CGPoint(x: 150, y: 40), in: links) == 0)
        #expect(InternalLinks.target(at: CGPoint(x: 250, y: 40), in: links) == 1)
        #expect(InternalLinks.target(at: CGPoint(x: 150, y: 120), in: links) == 2)  // LastPage
        #expect(InternalLinks.target(at: CGPoint(x: 50, y: 120), in: links) == nil)  // https link
        #expect(InternalLinks.target(at: CGPoint(x: 350, y: 250), in: links) == nil)
    }

    @Test("the navigation model follows a clicked link like a keyboard jump")
    func navigatorFollowsLink() throws {
        let links = try scan()[0] ?? []
        var navigator = Navigator(pageCount: 3)
        let target = try #require(InternalLinks.target(at: CGPoint(x: 50, y: 40), in: links))
        let moved = navigator.go(to: target)
        #expect(moved)
        #expect(navigator.current == 2)
    }

    @Test("the thesis defense deck's backup index links resolve, when the deck is present")
    func realDeck() throws {
        let url = URL(fileURLWithPath: "/Users/rubens/projects/masters/thesis/defense/main.pdf")
        guard let doc = PDFDocument(url: url), doc.pageCount > 53 else { return }
        let links = InternalLinks.scan(doc)
        // The deck changes, so no page numbers are pinned: its first backup index page has
        // at least ten forward links (plus its own "Index" link; the section navigation of
        // the main slides has eight), and the first backup it points to links back to it.
        let index = try #require(
            links.keys.sorted().first { page in
                (links[page] ?? []).filter { $0.targetPage > page }.count >= 10
            })
        let firstBackup = try #require(links[index]?.first?.targetPage)
        #expect(firstBackup > index)
        #expect(links[firstBackup]?.contains { $0.targetPage == index } == true)
    }
}
