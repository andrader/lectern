import Testing

@testable import LecternCore

@Suite struct NotesProviderTests {
    private func doc(_ notes: [Int: String]) -> PdfpcDocument {
        var d = PdfpcDocument()
        for (i, n) in notes { d.pages[i] = PdfpcPage(idx: i, note: n) }
        return d
    }

    @Test func pdfpcNoteWins() {
        let p = NotesProvider.make(
            pdfpc: doc([1: "from pdfpc"]), annotationNotes: [1: "from annot", 2: "annot only"],
            overlays: [0, 0, 0])
        #expect(p.note(forPage: 1) == "from pdfpc")
        #expect(p.note(forPage: 2) == "annot only")
        #expect(p.note(forPage: 0) == "")
    }

    @Test func emptyOrBlankPdfpcNoteFallsThroughToAnnotations() {
        let p = NotesProvider.make(
            pdfpc: doc([0: "", 1: " \n "]), annotationNotes: [0: "a0", 1: "a1"], overlays: [0, 0])
        #expect(p.note(forPage: 0) == "a0")
        #expect(p.note(forPage: 1) == "a1")
    }

    @Test func noPdfpcUsesAnnotations() {
        let p = NotesProvider.make(pdfpc: nil, annotationNotes: [0: "x"], overlays: [])
        #expect(p.note(forPage: 0) == "x")
        #expect(p.note(forPage: 5) == "")
        #expect(p.note(forPage: -1) == "")
    }

    @Test func nothingAnywhereIsEmpty() {
        let p = NotesProvider.make(pdfpc: nil, annotationNotes: [:], overlays: [0, 1])
        #expect(p.note(forPage: 0) == "")
        #expect(p.note(forPage: 1) == "")
    }

    @Test func overlayPagesInheritFromGroup() {
        // pages: 0 | 1 2 3 (group, note on 1) | 4 | 5 6 (group, no note)
        let overlays = [0, 0, 1, 2, 0, 0, 1]
        let p = NotesProvider.make(pdfpc: doc([1: "group note", 4: "other"]), annotationNotes: [:], overlays: overlays)
        #expect(p.note(forPage: 1) == "group note")
        #expect(p.note(forPage: 2) == "group note")
        #expect(p.note(forPage: 3) == "group note")
        #expect(p.note(forPage: 4) == "other")
        #expect(p.note(forPage: 5) == "")
        #expect(p.note(forPage: 6) == "")
    }

    @Test func inheritanceNeverCrossesGroupStartAndUsesNearest() {
        let overlays = [0, 1, 2, 3]
        let p = NotesProvider.make(pdfpc: doc([0: "start", 2: "middle"]), annotationNotes: [:], overlays: overlays)
        #expect(p.note(forPage: 1) == "start")
        #expect(p.note(forPage: 2) == "middle")
        #expect(p.note(forPage: 3) == "middle")
        // A new group (overlay 0) without a note does not inherit from the previous group.
        let q = NotesProvider.make(pdfpc: doc([0: "g1"]), annotationNotes: [:], overlays: [0, 1, 0, 1])
        #expect(q.note(forPage: 2) == "")
        #expect(q.note(forPage: 3) == "")
    }

    @Test func ownNoteOnOverlayPageBeatsInherited() {
        let p = NotesProvider.make(
            pdfpc: doc([0: "base"]), annotationNotes: [1: "annot on build"], overlays: [0, 1])
        #expect(p.note(forPage: 1) == "annot on build")
    }

    @Test func inheritanceWorksWithAnnotationNotes() {
        let p = NotesProvider.make(pdfpc: nil, annotationNotes: [0: "ann"], overlays: [0, 1, 2])
        #expect(p.note(forPage: 2) == "ann")
    }

    @Test func pagesBeyondOverlayArrayDoNotInherit() {
        let p = NotesProvider.make(pdfpc: doc([0: "n"]), annotationNotes: [:], overlays: [0])
        #expect(p.note(forPage: 1) == "")
    }

    @Test func compositeReturnsFirstNonEmpty() {
        let c = CompositeNotes([AnnotationNotes([:]), AnnotationNotes([0: "b"]), AnnotationNotes([0: "c"])])
        #expect(c.note(forPage: 0) == "b")
        #expect(c.note(forPage: 1) == "")
    }
}
