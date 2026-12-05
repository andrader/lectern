#!/bin/bash
# Regenerates everything under TestFixtures/ (idempotent). Requires ffmpeg and typst.
# Generated artifacts are committed, so `swift test` works without these tools.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIX="$ROOT/TestFixtures"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

for tool in ffmpeg typst swift; do
    command -v "$tool" >/dev/null || { echo "make-fixtures: '$tool' not found in PATH" >&2; exit 1; }
done

mkdir -p "$FIX/assets" "$FIX/linkforms" "$FIX/noted"

# Fixed creation timestamp so repeated runs produce identical PDFs.
TS=1767225600

# 1. demo video: 640x360, 4 s, h264 + aac, moving counter + tone, small.
#    -map_metadata -1 and -fflags +bitexact keep the output deterministic.
ffmpeg -nostdin -hide_banner -loglevel error -y \
    -f lavfi -i "testsrc2=size=640x360:rate=30" \
    -f lavfi -i "sine=frequency=440:sample_rate=44100" \
    -t 4 -c:v libx264 -preset medium -crf 30 -pix_fmt yuv420p \
    -c:a aac -b:a 64k -shortest \
    -map_metadata -1 -fflags +bitexact -flags:v +bitexact -flags:a +bitexact \
    -movflags +faststart \
    "$FIX/assets/demo.mp4"

# 2. main deck
typst compile --creation-timestamp "$TS" "$FIX/deck.typ" "$FIX/deck.pdf"

# 3. link-form variants (the absolute form is a fixed placeholder, no machine paths in the PDF)
typst compile --creation-timestamp "$TS" \
    "$FIX/linkforms/linkforms.typ" "$FIX/linkforms/linkforms.pdf"

# 4. deck.pdfpc is a committed source file; just verify it.
[ -f "$FIX/deck.pdfpc" ] || { echo "make-fixtures: $FIX/deck.pdfpc missing" >&2; exit 1; }

# 5. annotated PDF (Text annotations as notes, no sidecar). PDFKit output is not
#    byte-stable (random /ID), so only regenerate when deck.pdf or the script changed.
STAMP_FILE="$FIX/noted/.source.sha256"
NEW_STAMP="$(cat "$FIX/deck.pdf" "$ROOT/scripts/make-annotated-pdf.swift" | shasum -a 256 | cut -d' ' -f1)"
if [ ! -f "$FIX/noted/noted.pdf" ] || [ ! -f "$STAMP_FILE" ] || [ "$(cat "$STAMP_FILE")" != "$NEW_STAMP" ]; then
    swift "$ROOT/scripts/make-annotated-pdf.swift" "$FIX/deck.pdf" "$FIX/noted/noted.pdf"
    echo "$NEW_STAMP" > "$STAMP_FILE"
else
    echo "noted.pdf up to date"
fi

echo "fixtures up to date in $FIX"
