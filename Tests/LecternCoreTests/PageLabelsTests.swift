import Testing

@testable import LecternCore

@Suite struct PageLabelsTests {
    private func pdfpc(_ labels: [Int: String?]) -> PdfpcDocument {
        var d = PdfpcDocument()
        for (i, l) in labels { d.pages[i] = PdfpcPage(idx: i, label: l) }
        return d
    }

    @Test func fallsBackToPageNumbers() {
        let p = PageLabelProvider(pageCount: 3, pdfpc: nil, pdfLabels: [])
        #expect((0..<3).map(p.label(at:)) == ["1", "2", "3"])
    }

    @Test func pdfLabelsBeatNumbers() {
        let p = PageLabelProvider(pageCount: 3, pdfpc: nil, pdfLabels: ["i", nil, ""])
        #expect((0..<3).map(p.label(at:)) == ["i", "2", "3"])
    }

    @Test func pdfpcBeatsPdfLabelsAndEmptyIsIgnored() {
        let p = PageLabelProvider(
            pageCount: 3, pdfpc: pdfpc([0: "A", 1: ""]), pdfLabels: ["i", "ii", "iii"])
        #expect((0..<3).map(p.label(at:)) == ["A", "ii", "iii"])
    }

    @Test func outOfRangeLabelAndShortPdfLabelsAreSafe() {
        let p = PageLabelProvider(pageCount: 2, pdfpc: nil, pdfLabels: ["x"])
        #expect(p.label(at: 1) == "2")
        #expect(p.label(at: 9) == "10")
        #expect(p.label(at: -1) == "0")
        #expect(PageLabelProvider(pageCount: -3, pdfpc: nil, pdfLabels: []).pageCount == 0)
    }

    @Test func repeatedLabelsResolveToAllIndices() {
        var labels: [Int: String?] = [:]
        for i in 0..<55 { labels[i] = String(i + 1) }
        labels[52] = "52"  // idx 51 and 52 both "52", like the real deck
        for i in 53..<55 { labels[i] = String(i) }
        let p = PageLabelProvider(pageCount: 55, pdfpc: pdfpc(labels), pdfLabels: [])
        #expect(p.indices(forLabel: "52") == [51, 52])
        #expect(p.index(forLabel: "52") == 51)
        #expect(p.index(forLabel: "nope") == nil)
        #expect(p.indices(forLabel: "nope").isEmpty)
        #expect(p.index(forLabel: "1") == 0)
    }

    @Test func counterLabelShowsPageWhenDifferent() {
        var labels: [Int: String?] = [:]
        for i in 0..<53 { labels[i] = String(i + 1) }
        labels[52] = "52"
        let p = PageLabelProvider(pageCount: 53, pdfpc: pdfpc(labels), pdfLabels: [])
        #expect(p.counterLabel(at: 0) == "1")
        #expect(p.counterLabel(at: 51) == "52")
        #expect(p.counterLabel(at: 52) == "52 (p 53)")
    }
}
