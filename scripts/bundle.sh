#!/bin/bash
# Assemble build/Lectern.app from the release executable and sign it (see the signing identity below).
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
    OLD="$DEST/Lectern.app.$(date +%H%M%S)"
    mv "$APP" "$OLD"
    scripts/lsunregister.sh "$OLD"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lectern"
sed "s/@VERSION@/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Signing identity: LECTERN_SIGN_IDENTITY if set ("-" forces ad-hoc), else the first valid "Apple Development"
# identity in the keychain, else ad-hoc. A real identity gives a designated requirement that does not change
# between builds, so macOS keeps permissions such as Input Monitoring; an ad-hoc signature is tied to the binary's
# hash, so every build is a new app to macOS.
IDENTITY="${LECTERN_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development: /{print $2; exit}')"
fi
IDENTITY="${IDENTITY:--}"
codesign --force --deep -s "$IDENTITY" "$APP"
if [[ "$IDENTITY" == "-" ]]; then
    echo "built $APP (version $VERSION, ad-hoc signed: permissions like Input Monitoring must be granted again after each build)"
else
    echo "built $APP (version $VERSION, signed with $(codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/{print $2; exit}'))"
fi
