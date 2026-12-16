PREFIX  ?= $(HOME)/.local
BINDIR  ?= $(PREFIX)/bin
CFGDIR  ?= $(HOME)/.config/weave
SRC     := $(CURDIR)/weave.elv
TARGET  := $(BINDIR)/weave

.PHONY: help check install uninstall

help:
	@echo "Usage:"
	@echo "  make check      Verify required runtime dependencies"
	@echo "  make install    Install weave to $(TARGET)"
	@echo "  make uninstall  Remove $(TARGET)"

check:
	@for cmd in elvish curl tar sha256sum find unzip; do \
		command -v $$cmd >/dev/null 2>&1 || { echo "Missing dependency: $$cmd"; exit 1; }; \
	done
	@echo "All required dependencies are present."

install: check
	@mkdir -p "$(BINDIR)" "$(CFGDIR)"
	@install -m 755 "$(SRC)" "$(TARGET)"
	@echo "Installed: $(TARGET)"
	@if [ ! -f "$(CFGDIR)/weave.toml" ]; then \
		touch "$(CFGDIR)/weave.toml"; \
		echo "Created empty manifest: $(CFGDIR)/weave.toml"; \
	fi

uninstall:
	@rm -f "$(TARGET)"
	@echo "Removed: $(TARGET)"
