// Lectern test deck: 9 pages, 16:10 (453.5pt x 283.5pt).
//
// Page index (0-based) -> content:
//   0 title            1 bullets
//   2,3,4 build pages (overlay 0,1,2 in deck.pdfpc)
//   5 hidden page (hidden:true in deck.pdfpc)
//   6 video slide (link to assets/demo.mp4 over a 60%-wide coloured box)
//   7 missing-video slide (link to assets/missing.mp4)
//   8 final slide
#set page(width: 453.5pt, height: 283.5pt, margin: 24pt, numbering: "1")
#set text(size: 16pt)

#let title(t) = text(size: 22pt, weight: "bold")[#t]

// 0: title
#align(center + horizon)[
  #text(size: 30pt, weight: "bold")[Lectern Test Deck]
  #v(8pt)
  Fixture for automated tests
]
#pagebreak()

// 1: bullets
#title[Bullets]
#v(8pt)
- First point
- Second point with unicode: café, naïve, 日本語, ∑ x²
- Third point
#pagebreak()

// 2..4: build pages
#title[Build]
#v(8pt)
- Step one
#pagebreak()
#title[Build]
#v(8pt)
- Step one
- Step two
#pagebreak()
#title[Build]
#v(8pt)
- Step one
- Step two
- Step three
#pagebreak()

// 5: hidden page
#title[Hidden backup slide]
#v(8pt)
This page is hidden in deck.pdfpc.
#pagebreak()

// 6: video slide
#title[Video]
#v(8pt)
#align(center)[
  #link("assets/demo.mp4")[
    #rect(width: 60%, height: 150pt, fill: rgb("#2a7de1"), radius: 6pt)[
      #align(center + horizon)[
        #text(fill: white, size: 20pt, weight: "bold")[Play demo]
      ]
    ]
  ]
]
#pagebreak()

// 7: missing video
#title[Missing video]
#v(8pt)
#align(center)[
  #link("assets/missing.mp4")[
    #rect(width: 50%, height: 90pt, fill: rgb("#d9534f"), radius: 6pt)[
      #align(center + horizon)[
        #text(fill: white, size: 18pt, weight: "bold")[Missing clip]
      ]
    ]
  ]
]
#pagebreak()

// 8: final
#align(center + horizon)[
  #text(size: 28pt, weight: "bold")[Thank you]
]
