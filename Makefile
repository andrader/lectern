STAMP := $(shell date +%Y%m%d)
REMOVED := $(or $(TMPDIR),/tmp)/lectern-removed-$(STAMP)
INSTALL_DIR := $(HOME)/Applications

BIN_DIR := $(HOME)/.local/bin

.PHONY: build app icon install test fixtures clean

build:
	swift build -c release

app: build
	scripts/bundle.sh

install: app
	mkdir -p "$(INSTALL_DIR)" "$(REMOVED)"
	@if [ -e "$(INSTALL_DIR)/Lectern.app" ]; then \
		mv "$(INSTALL_DIR)/Lectern.app" "$(REMOVED)/Lectern.app.$$(date +%H%M%S)"; \
	fi
	ditto build/Lectern.app "$(INSTALL_DIR)/Lectern.app"
	@echo "installed $(INSTALL_DIR)/Lectern.app"
	@if [ -d "$(BIN_DIR)" ]; then \
		install -m 755 scripts/lectern "$(BIN_DIR)/lectern"; \
		echo "installed $(BIN_DIR)/lectern"; \
	else \
		echo "$(BIN_DIR) does not exist, so the 'lectern' command was not installed."; \
		echo "To get it: mkdir -p $(BIN_DIR), add it to PATH (e.g. export PATH=\"$(BIN_DIR):\$$PATH\" in ~/.zshrc), then run 'make install' again."; \
	fi

# Regenerate Resources/AppIcon.icns (committed) from scripts/make-icon.swift.
icon:
	scripts/make-icon.sh

test:
	swift test

fixtures:
	@if [ -x scripts/make-fixtures.sh ]; then \
		scripts/make-fixtures.sh; \
	else \
		echo "scripts/make-fixtures.sh not present yet; nothing to do"; \
	fi

clean:
	mkdir -p "$(REMOVED)"
	@for d in build .build; do \
		if [ -e "$$d" ]; then mv "$$d" "$(REMOVED)/$$d.$$(date +%H%M%S)"; fi; \
	done
