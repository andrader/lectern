import Foundation

/// Source of presenter notes for a 0-based page. Returns an empty string when there is none.
public protocol NotesSource: Sendable {
    func note(forPage page: Int) -> String
}

/// Notes from the pdfpc sidecar (`note` of each page entry).
public struct PdfpcNotes: NotesSource {
    private let notes: [Int: String]

    public init(_ document: PdfpcDocument?) {
        var map: [Int: String] = [:]
        for (idx, page) in document?.pages ?? [:] {
            if let n = page.note, !n.isBlank { map[idx] = n }
        }
        notes = map
    }

    public func note(forPage page: Int) -> String { notes[page] ?? "" }
}

/// Notes taken from PDF text annotations (prefetched on the main thread, see `PdfAnnotationExtractor`).
public struct AnnotationNotes: NotesSource {
    private let notes: [Int: String]

    public init(_ notes: [Int: String]) {
        self.notes = notes.filter { !$0.value.isBlank }
    }

    public func note(forPage page: Int) -> String { notes[page] ?? "" }
}

/// First non-empty note among the sources, in order.
public struct CompositeNotes: NotesSource {
    private let sources: [any NotesSource]

    public init(_ sources: [any NotesSource]) { self.sources = sources }

    public func note(forPage page: Int) -> String {
        for s in sources {
            let n = s.note(forPage: page)
            if !n.isBlank { return n }
        }
        return ""
    }
}

/// Final notes resolution: pdfpc note > annotation note > (for overlay pages) the note of the nearest previous page
/// of the same logical slide > empty.
public struct NotesProvider: NotesSource {
    private let source: any NotesSource
    private let overlays: [Int]

    /// - Parameter overlays: overlay value per page index (0 starts a logical slide). Pages beyond the array are
    ///   treated as overlay 0.
    public init(source: any NotesSource, overlays: [Int]) {
        self.source = source
        self.overlays = overlays
    }

    public static func make(
        pdfpc: PdfpcDocument?,
        annotationNotes: [Int: String],
        overlays: [Int]
    ) -> NotesProvider {
        NotesProvider(
            source: CompositeNotes([PdfpcNotes(pdfpc), AnnotationNotes(annotationNotes)]),
            overlays: overlays
        )
    }

    public func note(forPage page: Int) -> String {
        var i = page
        while true {
            let n = source.note(forPage: i)
            if !n.isBlank { return n }
            guard i >= 1, i < overlays.count, overlays[i] > 0 else { return "" }
            i -= 1
        }
    }
}

extension String {
    fileprivate var isBlank: Bool {
        allSatisfy { $0.isWhitespace || $0.isNewline }
    }
}
