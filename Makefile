STAMP := $(shell date +%Y%m%d)
REMOVED := $(or $(TMPDIR),/tmp)/lectern-removed-$(STAMP)
INSTALL_DIR := $(HOME)/Applications

.PHONY: build app install test fixtures clean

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
