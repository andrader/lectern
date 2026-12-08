import CoreGraphics
import Foundation
import PDFKit

/// A link annotation that jumps to another page of the same PDF (a `/GoTo` action, a `/Dest` entry, or a
/// `/Named` action such as NextPage). Typst's `#link(<label>)` produces these.
public struct InternalLink: Equatable, Sendable {
    /// 0-based page the link is on.
    public var page: Int
    /// Link rectangle in PDF page coordinates (origin bottom-left).
    public var bounds: CGRect
    /// 0-based page the link jumps to.
    public var targetPage: Int

    public init(page: Int, bounds: CGRect, targetPage: Int) {
        self.page = page
        self.bounds = bounds
        self.targetPage = targetPage
    }
}

public enum InternalLinks {
    /// Internal links per 0-based page index, in annotation order. Destinations are resolved by PDFKit
    /// (explicit, named and old-style `/Dests` all work); links whose target page cannot be found are dropped.
    @MainActor
    public static func scan(_ document: PDFDocument) -> [Int: [InternalLink]] {
        var result: [Int: [InternalLink]] = [:]
        let count = document.pageCount
        for index in 0..<count {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.type == "Link" {
                guard let target = targetPage(of: annotation, from: index, in: document), (0..<count).contains(target) else {
                    continue
                }
                result[index, default: []].append(
                    InternalLink(page: index, bounds: annotation.bounds, targetPage: target)
                )
            }
        }
        return result
    }

    /// The page an internal link under `point` (absolute page space) jumps to, topmost (last) link first.
    public static func target(at point: CGPoint, in links: [InternalLink]) -> Int? {
        links.last(where: { $0.bounds.contains(point) })?.targetPage
    }

    @MainActor
    private static func targetPage(of annotation: PDFAnnotation, from index: Int, in document: PDFDocument) -> Int? {
        if let goTo = annotation.action as? PDFActionGoTo {
            return pageIndex(of: goTo.destination, in: document)
        }
        if let named = annotation.action as? PDFActionNamed {
            switch named.name {
            case .nextPage: return index + 1
            case .previousPage: return index - 1
            case .firstPage: return 0
            case .lastPage: return document.pageCount - 1
            default: return nil
            }
        }
        if annotation.action == nil, let destination = annotation.destination {
            return pageIndex(of: destination, in: document)
        }
        return nil
    }

    @MainActor
    private static func pageIndex(of destination: PDFDestination, in document: PDFDocument) -> Int? {
        guard let page = destination.page else { return nil }
        let index = document.index(for: page)
        return index == NSNotFound ? nil : index
    }
}
