#!/bin/bash
# Regenerate Resources/AppIcon.icns: draw the iconset with scripts/make-icon.swift (CoreGraphics/AppKit),
# then convert it with iconutil. Uses macOS tools only. The .icns is committed; run `make icon` to redo it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

WORK="${TMPDIR:-/tmp}/lectern-icon"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

swift scripts/make-icon.swift "$ICONSET"
mkdir -p Resources
iconutil -c icns -o Resources/AppIcon.icns "$ICONSET"
echo "wrote Resources/AppIcon.icns (preview: $ICONSET/icon_512x512@2x.png)"
