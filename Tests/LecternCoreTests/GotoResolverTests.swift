import Testing

@testable import LecternCore

@Suite struct GotoResolverTests {
    /// 6 pages: labels 1, 2, 2, 3, 4, A (page 3 repeats label "2", page 6 is labelled "A").
    private func labels() -> PageLabelProvider {
        var pdfpc = PdfpcDocument()
        for (i, label) in ["1", "2", "2", "3", "4", "A"].enumerated() {
            pdfpc.pages[i] = PdfpcPage(idx: i, label: label)
        }
        return PageLabelProvider(pageCount: 6, pdfpc: pdfpc, pdfLabels: [])
    }

    @Test func labelsComeBeforePageNumbers() {
        // "3" is the label of page 4 (index 3), not page number 3.
        #expect(GotoResolver.target(for: "3", labels: labels(), current: 0) == 3)
        #expect(GotoResolver.target(for: "A", labels: labels(), current: 0) == 5)
    }

    @Test func repeatedLabelsCycle() {
        let l = labels()
        #expect(GotoResolver.target(for: "2", labels: l, current: 0) == 1)
        #expect(GotoResolver.target(for: "2", labels: l, current: 1) == 2)
        #expect(GotoResolver.target(for: "2", labels: l, current: 2) == 1)  // wraps to the first
        #expect(GotoResolver.target(for: "2", labels: l, current: 5) == 1)
    }

    @Test func pageNumbersWhenNoLabelMatches() {
        // No page is labelled "5" or "6", so they are page numbers.
        #expect(GotoResolver.target(for: "5", labels: labels(), current: 0) == 4)
        #expect(GotoResolver.target(for: "6", labels: labels(), current: 0) == 5)
    }

    @Test func unknownTargetsAreNil() {
        let l = labels()
        #expect(GotoResolver.target(for: "7", labels: l, current: 0) == nil)
        #expect(GotoResolver.target(for: "0", labels: l, current: 0) == nil)
        #expect(GotoResolver.target(for: "-1", labels: l, current: 0) == nil)
        #expect(GotoResolver.target(for: "zz", labels: l, current: 0) == nil)
        #expect(GotoResolver.target(for: "", labels: l, current: 0) == nil)
        #expect(GotoResolver.target(for: "  ", labels: l, current: 0) == nil)
    }

    @Test func surroundingSpacesAreIgnored() {
        #expect(GotoResolver.target(for: " 3 ", labels: labels(), current: 0) == 3)
    }

    @Test func plainNumbersWithoutPdfpcLabels() {
        let l = PageLabelProvider(pageCount: 10, pdfpc: nil, pdfLabels: [])
        #expect(GotoResolver.target(for: "10", labels: l, current: 0) == 9)
        #expect(GotoResolver.target(for: "1", labels: l, current: 5) == 0)
        #expect(GotoResolver.target(for: "11", labels: l, current: 0) == nil)
    }
}
