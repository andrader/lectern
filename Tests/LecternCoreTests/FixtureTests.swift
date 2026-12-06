import AVFoundation
import Foundation
import PDFKit
import Testing

/// Locates files under `TestFixtures/` relative to this source file (no Bundle resources).
enum TestFixturePaths {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // LecternCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // repo root
        .appendingPathComponent("TestFixtures", isDirectory: true)

    static var deckPDF: URL { root.appendingPathComponent("deck.pdf") }
    static var deckPdfpc: URL { root.appendingPathComponent("deck.pdfpc") }
    static var demoVideo: URL { root.appendingPathComponent("assets/demo.mp4") }
    static var notedPDF: URL { root.appendingPathComponent("noted/noted.pdf") }
    static var linkFormsPDF: URL { root.appendingPathComponent("linkforms/linkforms.pdf") }
}

@MainActor
@Suite("Fixtures")
struct FixtureTests {
    @Test("deck.pdf has 9 pages at 16:10 and at least two link annotations")
    func deckPDF() throws {
        let doc = try #require(PDFDocument(url: TestFixturePaths.deckPDF))
        #expect(doc.pageCount == 9)
        for i in 0..<doc.pageCount {
            let size = try #require(doc.page(at: i)).bounds(for: .mediaBox).size
            #expect(abs(size.width - 453.5) < 0.1)
            #expect(abs(size.height - 283.5) < 0.1)
        }
        var linkCount = 0
        for i in 0..<doc.pageCount {
            let annotations = try #require(doc.page(at: i)).annotations
            linkCount += annotations.filter { ($0.type ?? "").hasSuffix("Link") }.count
        }
        #expect(linkCount >= 2)
    }

    @Test("deck.pdfpc is format 2 with overlays, a hidden page, repeated labels and notes")
    func deckPdfpc() throws {
        let data = try Data(contentsOf: TestFixturePaths.deckPdfpc)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["pdfpcFormat"] as? Int == 2)
        let pages = try #require(json["pages"] as? [[String: Any]])
        #expect(pages.count == 9)
        #expect(pages.compactMap { $0["overlay"] as? Int }.prefix(5).map { $0 } == [0, 0, 0, 1, 2])
        #expect(pages.filter { $0["hidden"] as? Bool == true }.count == 1)
        let labels = pages.compactMap { $0["label"] as? String }
        #expect(Set(labels).count < labels.count, "a label must repeat")
        let notes = pages.compactMap { $0["note"] as? String }
        #expect(notes.count >= 3)
        #expect(notes.contains { $0.contains("\n\n") })
        #expect(notes.contains { $0.contains("日本語") })
        #expect(pages.contains { $0["note"] == nil }, "some pages have no note")
    }

    @Test("demo.mp4 is small, ~4 s, h264 video plus aac audio")
    // nonisolated: older SDKs (Xcode 16 on CI) reject sending [AVAssetTrack] into the main actor.
    nonisolated func demoVideo() async throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: TestFixturePaths.demoVideo.path)
        let size = try #require(attrs[.size] as? Int)
        #expect(size > 0 && size < 1_000_000)

        let asset = AVURLAsset(url: TestFixturePaths.demoVideo)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 4.0) < 0.3)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(video.count == 1)
        #expect(audio.count == 1)
        let videoSize = try await #require(video.first).load(.naturalSize)
        #expect(videoSize == CGSize(width: 640, height: 360))
    }

    @Test("noted.pdf carries Text annotations as notes and no sidecar")
    func notedPDF() throws {
        let doc = try #require(PDFDocument(url: TestFixturePaths.notedPDF))
        #expect(doc.pageCount == 9)
        func texts(_ index: Int) throws -> [String] {
            try #require(doc.page(at: index)).annotations
                .filter { ($0.type ?? "").hasSuffix("Text") }
                .compactMap(\.contents)
        }
        #expect(try texts(0).count == 1)
        #expect(try texts(2).count == 2)
        #expect(try texts(6).count == 1)
        #expect(try texts(1).isEmpty)
        #expect(try texts(6).first?.contains("\n\n") == true)
        let sidecar = TestFixturePaths.notedPDF.deletingPathExtension().appendingPathExtension("pdfpc")
        #expect(!FileManager.default.fileExists(atPath: sidecar.path))
    }

    @Test("linkforms.pdf has one link per form")
    func linkFormsPDF() throws {
        let doc = try #require(PDFDocument(url: TestFixturePaths.linkFormsPDF))
        #expect(doc.pageCount == 8)
        for i in 0..<doc.pageCount {
            let links = try #require(doc.page(at: i)).annotations.filter { ($0.type ?? "").hasSuffix("Link") }
            #expect(links.count == 1, "page \(i)")
        }
    }
}
