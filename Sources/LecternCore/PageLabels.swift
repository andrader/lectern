import Foundation

/// Resolves page labels. Precedence: pdfpc `label` (non-empty) > PDF page label > `String(idx + 1)`.
public struct PageLabelProvider: Sendable {
    public let pageCount: Int
    private let labels: [String]

    public init(pageCount: Int, pdfpc: PdfpcDocument?, pdfLabels: [String?]) {
        self.pageCount = max(0, pageCount)
        var resolved: [String] = []
        resolved.reserveCapacity(self.pageCount)
        for i in 0..<self.pageCount {
            if let l = pdfpc?.pages[i]?.label, !l.isEmpty {
                resolved.append(l)
            } else if i < pdfLabels.count, let l = pdfLabels[i], !l.isEmpty {
                resolved.append(l)
            } else {
                resolved.append(String(i + 1))
            }
        }
        labels = resolved
    }

    /// Label of the 0-based page; out-of-range indices fall back to `String(index + 1)`.
    public func label(at index: Int) -> String {
        labels.indices.contains(index) ? labels[index] : String(index + 1)
    }

    /// Slide counter text: `label`, or `label (p N)` when the label differs from the 1-based page number.
    public func counterLabel(at index: Int) -> String {
        let l = label(at: index)
        let number = String(index + 1)
        return l == number ? l : "\(l) (p \(number))"
    }

    /// All 0-based pages carrying `label`, ascending (labels may repeat).
    public func indices(forLabel label: String) -> [Int] {
        labels.indices.filter { labels[$0] == label }
    }

    /// First page carrying `label`.
    public func index(forLabel label: String) -> Int? {
        labels.firstIndex(of: label)
    }
}
