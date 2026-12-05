import CoreGraphics
import Foundation

/// A link annotation target as found in the PDF, before any interpretation.
public struct RawLink: Equatable, Sendable {
    /// 0-based page index.
    public var page: Int
    /// Link rectangle in PDF page coordinates (origin bottom-left).
    public var bounds: CGRect
    /// The raw target string (URI, or file specification of a Launch/GoToR action).
    public var target: String

    public init(page: Int, bounds: CGRect, target: String) {
        self.page = page
        self.bounds = bounds
        self.target = target
    }
}

/// A link that resolves to a playable local video file.
public struct VideoLink: Sendable, Equatable {
    /// 0-based page index.
    public var page: Int
    /// Link rectangle in PDF page coordinates (origin bottom-left).
    public var rectInPage: CGRect
    /// Absolute file URL of the video.
    public var url: URL
    /// Whether the file existed when the link was resolved.
    public var exists: Bool

    public init(page: Int, rectInPage: CGRect, url: URL, exists: Bool) {
        self.page = page
        self.rectInPage = rectInPage
        self.url = url
        self.exists = exists
    }
}

/// Outcome of interpreting a raw link target.
public enum ResolvedTarget: Equatable, Sendable {
    /// A playable video (mp4, m4v, mov). `exists` reports file presence.
    case video(URL, exists: Bool)
    /// A recognised video container Lectern cannot play (webm, mkv).
    case unsupportedVideo(URL)
    /// A local file or path that is not a video.
    case notVideo
    /// A non-file scheme (http, https, mailto, ...): never played in v1.
    case unsupportedScheme
}

/// Pure string/URL logic turning link targets into video file URLs.
///
/// Accepted forms (all relative forms resolve against the PDF's directory):
/// - `assets/demo.mp4`, `./assets/demo.mp4`, `../up/x.mov`
/// - `file:assets/demo.mp4` (opaque relative), `file:/abs/x.mp4`,
///   `file:///abs/x.mp4`, `file://localhost/abs/x.mp4`
/// - percent-encoded paths (`my%20demo.mp4`) and literal spaces
/// - upper-case extensions (`.MP4`)
/// A trailing `#fragment` or `?query` is ignored.
public enum VideoLinkResolver {
    public static let playableExtensions: Set<String> = ["mp4", "m4v", "mov"]
    public static let unsupportedExtensions: Set<String> = ["webm", "mkv"]

    public static func resolve(
        raw: String,
        pdfURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> ResolvedTarget {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .notVideo }

        var rest = trimmed
        let hasScheme = schemePrefix(of: trimmed) != nil
        if let scheme = schemePrefix(of: trimmed) {
            guard scheme.lowercased() == "file" else { return .unsupportedScheme }
            rest = String(trimmed.dropFirst(scheme.count + 1))
            if rest.hasPrefix("//") {
                // file://host/path: only an empty host or "localhost" is local.
                let afterSlashes = rest.dropFirst(2)
                let hostEnd = afterSlashes.firstIndex(of: "/") ?? afterSlashes.endIndex
                let host = afterSlashes[afterSlashes.startIndex..<hostEnd].lowercased()
                guard host.isEmpty || host == "localhost" else { return .unsupportedScheme }
                rest = String(afterSlashes[hostEnd...])
            }
        }

        // In a URI (file: scheme) `#` and `?` start the fragment / query, so they are always dropped (e.g. "#t=5").
        // A bare relative path may legitimately contain them (`demo#1.mp4`): try the whole string first and
        // fall back to the stripped one.
        var candidates = [rest]
        if let cut = rest.firstIndex(where: { $0 == "#" || $0 == "?" }) {
            let stripped = String(rest[rest.startIndex..<cut])
            candidates = hasScheme ? [stripped] : [rest, stripped]
        }

        var firstRecognised: ResolvedTarget?
        for candidate in candidates where !candidate.isEmpty {
            let decoded = candidate.removingPercentEncoding ?? candidate
            let url = fileURL(forPath: decoded, pdfURL: pdfURL)
            let ext = url.pathExtension.lowercased()
            if playableExtensions.contains(ext) {
                let exists = fileExists(url)
                if exists { return .video(url, exists: true) }
                firstRecognised = firstRecognised ?? .video(url, exists: false)
            } else if unsupportedExtensions.contains(ext) {
                firstRecognised = firstRecognised ?? .unsupportedVideo(url)
            }
        }
        return firstRecognised ?? .notVideo
    }

    /// Returns the URI scheme (without the colon) if `string` starts with one.
    /// A scheme is `[A-Za-z][A-Za-z0-9+.-]*` followed by `:`; anything containing
    /// a `/` before the first colon (e.g. `assets/a:b.mp4`) is a plain path.
    static func schemePrefix(of string: String) -> String? {
        guard let first = string.first, first.isASCII, first.isLetter else { return nil }
        var scheme = ""
        for ch in string {
            if ch == ":" { return scheme.count >= 2 ? scheme : nil }
            guard ch.isASCII, ch.isLetter || ch.isNumber || ch == "+" || ch == "-" || ch == "." else {
                return nil
            }
            scheme.append(ch)
        }
        return nil
    }

    private static func fileURL(forPath path: String, pdfURL: URL) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        let base = pdfURL.deletingLastPathComponent()
        return URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL.absoluteURL
    }
}
