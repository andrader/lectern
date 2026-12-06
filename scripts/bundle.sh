#!/bin/bash
# Assemble build/Lectern.app from the release executable and ad-hoc sign it.
# Run from anywhere; expects `swift build -c release` to have been done.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP="build/Lectern.app"
BIN=".build/release/Lectern"
# LECTERN_VERSION (set by the release workflow from the git tag) wins over Version.swift.
VERSION="${LECTERN_VERSION:-$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/LecternCore/Version.swift)}"
VERSION="${VERSION:-0.0.0}"

if [[ ! -x "$BIN" ]]; then
    echo "error: $BIN not found; run 'swift build -c release' first" >&2
    exit 1
fi

if [[ -e "$APP" ]]; then
    DEST="${TMPDIR:-/tmp}/lectern-removed-$(date +%Y%m%d)"
    mkdir -p "$DEST"
    mv "$APP" "$DEST/Lectern.app.$(date +%H%M%S)"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lectern"
sed "s/@VERSION@/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

codesign --force --deep -s - "$APP"
echo "built $APP (version $VERSION)"
