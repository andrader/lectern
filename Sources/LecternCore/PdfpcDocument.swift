import Foundation
import os

/// One page entry of a pdfpc sidecar file.
public struct PdfpcPage: Equatable, Sendable {
    public var idx: Int
    public var label: String?
    /// 0-based sub-slide index inside a logical slide (0 starts a new logical slide).
    public var overlay: Int
    public var forcedOverlay: Bool
    public var hidden: Bool
    public var note: String?

    public init(
        idx: Int,
        label: String? = nil,
        overlay: Int = 0,
        forcedOverlay: Bool = false,
        hidden: Bool = false,
        note: String? = nil
    ) {
        self.idx = idx
        self.label = label
        self.overlay = overlay
        self.forcedOverlay = forcedOverlay
        self.hidden = hidden
        self.note = note
    }
}

/// Parsed pdfpc sidecar (`deck.pdfpc`, JSON, format 2). Parsing is tolerant: see ``parse(data:)``.
public struct PdfpcDocument: Equatable, Sendable {
    public var format: Int
    public var disableMarkdown: Bool
    /// Pages keyed by 0-based page index.
    public var pages: [Int: PdfpcPage]
    /// Planned talk duration in minutes.
    public var duration: Double?
    public var noteFontSize: Double?
    public var lastMinutes: Double?
    public var endTime: String?
    public var savedSlide: Int?

    public init(
        format: Int = 2,
        disableMarkdown: Bool = false,
        pages: [Int: PdfpcPage] = [:],
        duration: Double? = nil,
        noteFontSize: Double? = nil,
        lastMinutes: Double? = nil,
        endTime: String? = nil,
        savedSlide: Int? = nil
    ) {
        self.format = format
        self.disableMarkdown = disableMarkdown
        self.pages = pages
        self.duration = duration
        self.noteFontSize = noteFontSize
        self.lastMinutes = lastMinutes
        self.endTime = endTime
        self.savedSlide = savedSlide
    }

    private static let log = Logger(subsystem: "local.rubens.lectern", category: "pdfpc")

    /// Parses pdfpc JSON data.
    ///
    /// Tolerance rules:
    /// - a UTF-8 BOM and surrounding whitespace/newlines are accepted;
    /// - empty data, invalid JSON or a non-object top level give `nil`;
    /// - unknown keys are ignored, missing keys take defaults (`pdfpcFormat` 2, no markdown flag);
    /// - a `pages` entry that is not an object is skipped; fields of the wrong type fall back to their default
    ///   (label/note `nil`, overlay 0, flags false);
    /// - a page without a usable `idx` uses its position in the `pages` array; a negative or non-integer `idx`
    ///   drops the entry; if two entries share an index the later one wins;
    /// - indices beyond the PDF page count cannot be detected here; use ``restricted(toPageCount:)``.
    public static func parse(data: Data) -> PdfpcDocument? {
        var data = data
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        if data.starts(with: bom) { data = data.dropFirst(bom.count) }
        guard !data.isEmpty,
            let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
            let root = json as? [String: Any]
        else { return nil }

        var doc = PdfpcDocument()
        if let v = int(root["pdfpcFormat"]) { doc.format = v }
        if let v = bool(root["disableMarkdown"]) { doc.disableMarkdown = v }
        doc.duration = double(root["duration"])
        doc.noteFontSize = double(root["noteFontSize"])
        doc.lastMinutes = double(root["lastMinutes"])
        doc.endTime = root["endTime"] as? String
        doc.savedSlide = int(root["savedSlide"])

        if let entries = root["pages"] as? [Any] {
            for (position, entry) in entries.enumerated() {
                guard let dict = entry as? [String: Any] else { continue }
                let idx = dict["idx"] == nil ? position : (int(dict["idx"]) ?? -1)
                guard idx >= 0 else { continue }
                doc.pages[idx] = PdfpcPage(
                    idx: idx,
                    label: dict["label"] as? String,
                    overlay: max(0, int(dict["overlay"]) ?? 0),
                    forcedOverlay: bool(dict["forcedOverlay"]) ?? false,
                    hidden: bool(dict["hidden"]) ?? false,
                    note: dict["note"] as? String
                )
            }
        }
        return doc
    }

    /// `deck.pdf` -> `deck.pdfpc` (same directory; any existing extension is replaced).
    public static func sidecarURL(forPDF pdf: URL) -> URL {
        pdf.deletingPathExtension().appendingPathExtension("pdfpc")
    }

    /// Loads the sidecar next to `pdf`. Returns `nil` when it is missing, unreadable or invalid (logged, never throws).
    public static func load(forPDF pdf: URL) -> PdfpcDocument? {
        if case .loaded(let doc, _) = read(forPDF: pdf) { return doc }
        return nil
    }

    /// The result of reading the sidecar next to a PDF.
    public enum SidecarRead: Equatable, Sendable {
        /// There is no sidecar file.
        case absent
        /// Parsed; the raw bytes are kept to tell whether it changed.
        case loaded(PdfpcDocument, Data)
        /// The file exists but cannot be read or parsed (a typo, or still being written).
        case broken
    }

    public static func read(forPDF pdf: URL) -> SidecarRead {
        let url = sidecarURL(forPDF: pdf)
        guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
        guard let data = try? Data(contentsOf: url) else {
            log.error("cannot read \(url.path, privacy: .public)")
            return .broken
        }
        guard let doc = parse(data: data) else {
            log.error("invalid pdfpc file \(url.path, privacy: .public)")
            return .broken
        }
        return .loaded(doc, data)
    }

    /// Copy without entries whose index is outside `0..<pageCount`.
    public func restricted(toPageCount pageCount: Int) -> PdfpcDocument {
        var copy = self
        copy.pages = pages.filter { $0.key >= 0 && $0.key < pageCount }
        return copy
    }

    public func page(at index: Int) -> PdfpcPage? { pages[index] }

    /// Effective overlay (build step) index per page, the single source for `OverlayMap` and `NotesProvider`.
    ///
    /// Touying/typst emit `overlay: 0` for every page and mark build pages only by repeating the label, so
    /// (following pdfpc's own rule) a page whose non-empty pdfpc label equals the previous page's label gets
    /// `max(pdfpc.overlay, previous + 1)`. Without a sidecar every page is `0` (its own logical slide).
    public static func derivedOverlays(of document: PdfpcDocument?, pageCount: Int) -> [Int] {
        var overlays = [Int](repeating: 0, count: max(0, pageCount))
        guard let document else { return overlays }
        for index in overlays.indices {
            let declared = document.pages[index]?.overlay ?? 0
            var value = declared
            if index > 0,
                let label = document.pages[index]?.label, !label.isEmpty,
                label == document.pages[index - 1]?.label
            {
                value = max(declared, overlays[index - 1] + 1)
            }
            overlays[index] = value
        }
        return overlays
    }

    // MARK: - Tolerant value helpers

    private static func isBool(_ value: Any?) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    private static func bool(_ value: Any?) -> Bool? {
        guard isBool(value), let n = value as? NSNumber else { return nil }
        return n.boolValue
    }

    private static func double(_ value: Any?) -> Double? {
        guard !isBool(value), let n = value as? NSNumber else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    private static func int(_ value: Any?) -> Int? {
        guard let d = double(value) else { return nil }
        return Int(exactly: d)
    }
}
