// Link-form variants, one per page, all pointing at the demo video.
// The absolute form uses a fixed placeholder so the generated PDF is machine independent.
#set page(width: 453.5pt, height: 283.5pt, margin: 24pt)
#set text(size: 14pt)

#let abs = "/nonexistent/lectern/demo.mp4"

#let form(label, target) = [
  #text(weight: "bold")[#label]
  #v(6pt)
  #link(target)[
    #rect(width: 70%, height: 100pt, fill: rgb("#2a7de1"))[
      #align(center + horizon)[#text(fill: white)[#raw(target)]]
    ]
  ]
]

// This PDF lives in TestFixtures/linkforms/, the real video in TestFixtures/assets/, so the relative
// forms go through `../` to resolve to the fixture video.
// 0: bare relative path
#form("relative path", "../assets/demo.mp4")
#pagebreak()
// 1: file: scheme, relative (opaque path)
#form("file: relative", "file:../assets/demo.mp4")
#pagebreak()
// 2: file:/// absolute
#form("file:/// absolute", "file://" + abs)
#pagebreak()
// 3: ./ prefix
#form("dot-slash", "./../assets/demo.mp4")
#pagebreak()
// 4: percent-encoded space (the file does not exist; only the decoding is checked)
#form("percent-encoded", "../assets/my%20demo.mp4")
#pagebreak()
// 5: parent directory, with a redundant segment
#form("parent dir", "../assets/../assets/demo.mp4")
#pagebreak()
// 6: remote (ignored by Lectern)
#form("https", "https://example.com/demo.mp4")
#pagebreak()
// 7: literal space in the path (PDFKit would percent-encode it; the raw string must stay as written)
#form("literal space", "../assets/my demo.mp4")
