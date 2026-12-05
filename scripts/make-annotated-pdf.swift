// Usage: swift scripts/make-annotated-pdf.swift <input.pdf> <output.pdf>
// Copies the input PDF and adds PDF Text (sticky note) annotations used as
// speaker notes (fallback when no .pdfpc sidecar exists).
//
//   page idx 0: one note ("Welcome note ...")
//   page idx 2: two notes; the LOWER one is added first, so reading order
//               (top to bottom) differs from insertion order
//   page idx 6: one note with unicode and a blank line
import Foundation
import PDFKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: make-annotated-pdf.swift <input.pdf> <output.pdf>\n".utf8))
    exit(2)
}
let inURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])

guard let doc = PDFDocument(url: inURL) else {
    FileHandle.standardError.write(Data("cannot open \(inURL.path)\n".utf8))
    exit(1)
}

func addNote(_ text: String, page index: Int, y: CGFloat) {
    guard let page = doc.page(at: index) else { return }
    let bounds = page.bounds(for: .mediaBox)
    let rect = CGRect(x: bounds.maxX - 40, y: y, width: 20, height: 20)
    let annotation = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
    annotation.contents = text
    page.addAnnotation(annotation)
}

addNote("Welcome note from an annotation.", page: 0, y: 200)
addNote("Lower note (added first).", page: 2, y: 40)
addNote("Upper note (added second).", page: 2, y: 220)
addNote("Video page note: café, 日本語.\n\nSecond paragraph.", page: 6, y: 120)

guard doc.write(to: outURL) else {
    FileHandle.standardError.write(Data("cannot write \(outURL.path)\n".utf8))
    exit(1)
}
print("wrote \(outURL.path)")
