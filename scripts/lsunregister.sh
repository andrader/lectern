#!/bin/bash
# Unregister moved-aside copies of Lectern.app from Launch Services.
# Usage: scripts/lsunregister.sh <path>...   (an app bundle, or a folder searched one level deep for *.app)
#
# Every copy stays registered under the same bundle id until it is unregistered, and System Settings (for example
# the Input Monitoring list) may then show the name of a stale copy such as "Lectern.app.210157". Missing paths and
# failures are ignored: this is cosmetic and must never fail a build.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[[ -x "$LSREGISTER" ]] || exit 0
for path in "$@"; do
    [[ -e "$path" ]] || continue
    if [[ "$path" == *.app || "$path" == *.app.* ]]; then
        "$LSREGISTER" -u "$path" >/dev/null 2>&1 || true
    else
        for app in "$path"/*.app; do
            [[ -e "$app" ]] && { "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true; }
        done
    fi
done
exit 0
