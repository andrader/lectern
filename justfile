stamp := `date +%Y%m%d`
removed := env("TMPDIR", "/tmp") + "/lectern-removed-" + stamp
install_dir := env("HOME") + "/Applications"
bin_dir := env("HOME") + "/.local/bin"

# List the available recipes
default:
    @just --list

# Build the release binary (swift build -c release)
build:
    swift build -c release

# Assemble and sign build/Lectern.app
app: build
    scripts/bundle.sh

# Copy the app to ~/Applications and the `lectern` command to ~/.local/bin
install: app
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "{{ install_dir }}" "{{ removed }}"
    if [ -e "{{ install_dir }}/Lectern.app" ]; then
        old="{{ removed }}/Lectern.app.$(date +%H%M%S)"
        mv "{{ install_dir }}/Lectern.app" "$old"
        scripts/lsunregister.sh "$old"
    fi
    ditto build/Lectern.app "{{ install_dir }}/Lectern.app"
    echo "installed {{ install_dir }}/Lectern.app"
    if [ -d "{{ bin_dir }}" ]; then
        install -m 755 scripts/lectern "{{ bin_dir }}/lectern"
        echo "installed {{ bin_dir }}/lectern"
    else
        echo "{{ bin_dir }} does not exist, so the 'lectern' command was not installed."
        echo "To get it: mkdir -p {{ bin_dir }}, add it to PATH (e.g. export PATH=\"{{ bin_dir }}:\$PATH\" in ~/.zshrc), then run 'just install' again."
    fi

# Regenerate Resources/AppIcon.icns (committed) from scripts/make-icon.swift
icon:
    scripts/make-icon.sh

# Run the unit tests (swift test)
test:
    swift test

# Regenerate TestFixtures/ (needs typst and ffmpeg)
fixtures:
    scripts/make-fixtures.sh

# Move build/ and .build/ aside into $TMPDIR/lectern-removed-YYYYMMDD
clean:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "{{ removed }}"
    for d in build .build; do
        if [ -e "$d" ]; then
            old="{{ removed }}/$d.$(date +%H%M%S)"
            mv "$d" "$old"
            scripts/lsunregister.sh "$old"
        fi
    done
