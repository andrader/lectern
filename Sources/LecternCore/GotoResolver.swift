import Foundation

/// Resolves what the user typed as a go-to target: the `g` key buffer and the editable slide counter.
public enum GotoResolver {
    /// The 0-based page for `text`, or nil when it names no page. A page label wins over a page number;
    /// when several pages carry the label, the first one after `current` is chosen (wrapping to the first),
    /// so repeating the jump cycles through them. Otherwise `text` is a 1-based page number in range.
    public static func target(for text: String, labels: PageLabelProvider, current: Int) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let matches = labels.indices(forLabel: text)
        if !matches.isEmpty {
            return matches.first { $0 > current } ?? matches[0]
        }
        if let number = Int(text), number >= 1, number <= labels.pageCount {
            return number - 1
        }
        return nil
    }
}
