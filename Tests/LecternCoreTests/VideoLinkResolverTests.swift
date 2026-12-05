import Foundation
import Testing
@testable import LecternCore

@Suite("VideoLinkResolver")
struct VideoLinkResolverTests {
    let pdfURL = URL(fileURLWithPath: "/Users/me/talks/deck/deck.pdf")
    let always: (URL) -> Bool = { _ in true }
    let never: (URL) -> Bool = { _ in false }

    private func video(_ raw: String, exists: (URL) -> Bool = { _ in true }) -> (URL, Bool)? {
        if case let .video(url, ex) = VideoLinkResolver.resolve(raw: raw, pdfURL: pdfURL, fileExists: exists) {
            return (url, ex)
        }
        return nil
    }

    @Test("bare relative path resolves against the PDF directory")
    func bareRelative() throws {
        let (url, exists) = try #require(video("assets/demo.mp4"))
        #expect(url.path == "/Users/me/talks/deck/assets/demo.mp4")
        #expect(url.isFileURL)
        #expect(exists)
    }

    @Test("dot-slash relative path")
    func dotSlash() throws {
        let (url, _) = try #require(video("./assets/demo.mp4"))
        #expect(url.path == "/Users/me/talks/deck/assets/demo.mp4")
    }

    @Test("file: scheme with relative opaque path (what Typst emits for file:assets/x.mp4)")
    func fileRelative() throws {
        let (url, _) = try #require(video("file:assets/demo.mp4"))
        #expect(url.path == "/Users/me/talks/deck/assets/demo.mp4")
    }

    @Test("file:///absolute")
    func fileTripleSlash() throws {
        let (url, _) = try #require(video("file:///Volumes/Media/clips/a.mp4"))
        #expect(url.path == "/Volumes/Media/clips/a.mp4")
    }

    @Test("file:/absolute and file://localhost/absolute")
    func fileSingleSlashAndLocalhost() throws {
        let (a, _) = try #require(video("file:/Volumes/Media/a.mp4"))
        #expect(a.path == "/Volumes/Media/a.mp4")
        let (b, _) = try #require(video("file://localhost/Volumes/Media/b.mp4"))
        #expect(b.path == "/Volumes/Media/b.mp4")
    }

    @Test("file:// with a remote host is unsupported")
    func fileRemoteHost() {
        #expect(VideoLinkResolver.resolve(raw: "file://server/share/a.mp4", pdfURL: pdfURL, fileExists: always) == .unsupportedScheme)
    }

    @Test("absolute path without scheme")
    func absoluteBare() throws {
        let (url, _) = try #require(video("/tmp/x/clip.mov"))
        #expect(url.path == "/tmp/x/clip.mov")
    }

    @Test("percent-encoded paths are decoded")
    func percentEncoded() throws {
        let (url, _) = try #require(video("assets/my%20demo%20clip.mp4"))
        #expect(url.path == "/Users/me/talks/deck/assets/my demo clip.mp4")
        let (url2, _) = try #require(video("file:///Users/me/caf%C3%A9/v.mp4"))
        #expect(url2.path == "/Users/me/café/v.mp4")
    }

    @Test("literal spaces and unicode are kept")
    func spaces() throws {
        let (url, _) = try #require(video("my assets/démo vidéo.mp4"))
        #expect(url.path == "/Users/me/talks/deck/my assets/démo vidéo.mp4")
    }

    @Test("a literal percent that is not an escape survives")
    func strayPercent() throws {
        let (url, _) = try #require(video("assets/100%.mp4"))
        #expect(url.path == "/Users/me/talks/deck/assets/100%.mp4")
    }

    @Test("upper-case and mixed-case extensions")
    func uppercaseExtension() throws {
        _ = try #require(video("assets/DEMO.MP4"))
        _ = try #require(video("assets/clip.Mov"))
        _ = try #require(video("assets/clip.M4V"))
    }

    @Test("parent directory components are normalised")
    func parentDirectory() throws {
        let (url, _) = try #require(video("../up/x.mov"))
        #expect(url.path == "/Users/me/talks/up/x.mov")
        let (url2, _) = try #require(video("a/../b/./c.mp4"))
        #expect(url2.path == "/Users/me/talks/deck/b/c.mp4")
    }

    @Test("missing file is reported with exists == false")
    func missingFile() throws {
        let (url, exists) = try #require(video("assets/missing.mp4", exists: never))
        #expect(url.lastPathComponent == "missing.mp4")
        #expect(!exists)
    }

    @Test("existence closure receives the resolved URL")
    func existsReceivesResolvedURL() {
        var seen: [String] = []
        _ = VideoLinkResolver.resolve(raw: "assets/demo.mp4", pdfURL: pdfURL) { url in
            seen.append(url.path)
            return true
        }
        #expect(seen == ["/Users/me/talks/deck/assets/demo.mp4"])
    }

    @Test("fragment and query are ignored")
    func fragmentAndQuery() throws {
        let (a, _) = try #require(video("assets/demo.mp4#t=5"))
        #expect(a.lastPathComponent == "demo.mp4")
        let (b, _) = try #require(video("assets/demo.mp4?autoplay=1"))
        #expect(b.lastPathComponent == "demo.mp4")
    }

    @Test("bare relative path with # or ? in the file name: whole string first, stripped as fallback")
    func hashInBareFileName() throws {
        let whole = "/Users/me/talks/deck/clips/take#2.mp4"
        // The file named "take#2.mp4" exists: use it.
        let (a, ea) = try #require(video("clips/take#2.mp4", exists: { $0.path == whole }))
        #expect(a.path == whole && ea)
        // A "#t=5" suffix makes the whole string a non-video name, so the stripped path is used.
        let stripped = "/Users/me/talks/deck/clips/take.mp4"
        let (b, eb) = try #require(video("clips/take.mp4#t=5", exists: { $0.path == stripped }))
        #expect(b.path == stripped && eb)
        // Nothing exists: the whole string is still reported (missing), not the extension-less stripped form.
        let (c, ec) = try #require(video("clips/a?b.mp4", exists: { _ in false }))
        #expect(c.path == "/Users/me/talks/deck/clips/a?b.mp4" && !ec)
        // "?x=1" query on a bare path: the stripped file exists.
        let (d, ed) = try #require(video("clips/a.mp4?x=1", exists: { $0.path.hasSuffix("/a.mp4") }))
        #expect(d.lastPathComponent == "a.mp4" && ed)
    }

    @Test("file: URIs always drop the fragment and query")
    func fileSchemeStillStrips() throws {
        let (url, _) = try #require(video("file:clips/take.mp4#t=5"))
        #expect(url.lastPathComponent == "take.mp4")
        let (url2, _) = try #require(video("file:///a/b.mp4?x=1"))
        #expect(url2.path == "/a/b.mp4")
    }

    @Test("surrounding whitespace is trimmed")
    func whitespace() throws {
        _ = try #require(video("  assets/demo.mp4\n"))
    }

    @Test("http and https targets are never video links")
    func remoteIgnored() {
        #expect(VideoLinkResolver.resolve(raw: "https://x.example/y.mp4", pdfURL: pdfURL, fileExists: always) == .unsupportedScheme)
        #expect(VideoLinkResolver.resolve(raw: "HTTP://x.example/y.mp4", pdfURL: pdfURL, fileExists: always) == .unsupportedScheme)
        #expect(VideoLinkResolver.resolve(raw: "mailto:a@b.c", pdfURL: pdfURL, fileExists: always) == .unsupportedScheme)
    }

    @Test("webm and mkv are recognised but unsupported")
    func unsupportedContainers() {
        let webm = VideoLinkResolver.resolve(raw: "assets/a.webm", pdfURL: pdfURL, fileExists: always)
        #expect(webm == .unsupportedVideo(URL(fileURLWithPath: "/Users/me/talks/deck/assets/a.webm")))
        if case .unsupportedVideo = VideoLinkResolver.resolve(raw: "assets/a.MKV", pdfURL: pdfURL, fileExists: always) {} else {
            Issue.record("mkv should be unsupportedVideo")
        }
    }

    @Test("non-video files and empty targets")
    func notVideo() {
        #expect(VideoLinkResolver.resolve(raw: "assets/slides.pdf", pdfURL: pdfURL, fileExists: always) == .notVideo)
        #expect(VideoLinkResolver.resolve(raw: "assets/noextension", pdfURL: pdfURL, fileExists: always) == .notVideo)
        #expect(VideoLinkResolver.resolve(raw: "", pdfURL: pdfURL, fileExists: always) == .notVideo)
        #expect(VideoLinkResolver.resolve(raw: "   ", pdfURL: pdfURL, fileExists: always) == .notVideo)
        #expect(VideoLinkResolver.resolve(raw: "file:", pdfURL: pdfURL, fileExists: always) == .notVideo)
    }

    @Test("a colon inside a relative path is not a scheme")
    func colonInPath() throws {
        let (url, _) = try #require(video("clips/a:b.mp4"))
        #expect(url.path == "/Users/me/talks/deck/clips/a:b.mp4")
    }

    @Test("scheme detection")
    func schemeDetection() {
        #expect(VideoLinkResolver.schemePrefix(of: "file:assets/a.mp4") == "file")
        #expect(VideoLinkResolver.schemePrefix(of: "https://a/b") == "https")
        #expect(VideoLinkResolver.schemePrefix(of: "assets/a.mp4") == nil)
        #expect(VideoLinkResolver.schemePrefix(of: "a/b:c") == nil)
        #expect(VideoLinkResolver.schemePrefix(of: "C:\\x\\y.mp4") == nil)
        #expect(VideoLinkResolver.schemePrefix(of: "noColonAtAll") == nil)
    }

    @Test("PDF in a directory with spaces")
    func pdfDirectoryWithSpaces() throws {
        let spaced = URL(fileURLWithPath: "/Users/me/My Talks/deck.pdf")
        guard case let .video(url, _) = VideoLinkResolver.resolve(raw: "assets/demo.mp4", pdfURL: spaced, fileExists: always) else {
            Issue.record("expected video")
            return
        }
        #expect(url.path == "/Users/me/My Talks/assets/demo.mp4")
    }
}
