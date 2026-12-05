// Link-form variants, one per page, all pointing at the demo video.
// `abs` is injected by scripts/make-fixtures.sh: --input abs=/abs/path/to/demo.mp4
#set page(width: 453.5pt, height: 283.5pt, margin: 24pt)
#set text(size: 14pt)

#let abs = sys.inputs.at("abs", default: "/tmp/demo.mp4")

#let form(label, target) = [
  #text(weight: "bold")[#label]
  #v(6pt)
  #link(target)[
    #rect(width: 70%, height: 100pt, fill: rgb("#2a7de1"))[
      #align(center + horizon)[#text(fill: white)[#raw(target)]]
    ]
  ]
]

// 0: bare relative path
#form("relative path", "assets/demo.mp4")
#pagebreak()
// 1: file: scheme, relative (opaque path)
#form("file: relative", "file:assets/demo.mp4")
#pagebreak()
// 2: file:/// absolute
#form("file:/// absolute", "file://" + abs)
#pagebreak()
// 3: ./ prefix
#form("dot-slash", "./assets/demo.mp4")
#pagebreak()
// 4: percent-encoded space
#form("percent-encoded", "assets/my%20demo.mp4")
#pagebreak()
// 5: parent directory
#form("parent dir", "../assets/demo.mp4")
#pagebreak()
// 6: remote (ignored by Lectern)
#form("https", "https://example.com/demo.mp4")
