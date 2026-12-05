# makefile is used to make :make command in vim work out of the box
# Document a task by putting "## <description>" after its name. `make help` lists them.
.DEFAULT_GOAL := help

.PHONY: \
	help \
	init \
	build-debug.sh \
	test.sh \
	swift-test.sh \
	format.sh \
	lint.sh

help: ## Show this help
	@echo "Usage: make <task> [VAR=value ...]"
	@echo
	@echo "Tasks:"
	@grep -E '^[a-zA-Z0-9_.-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/^([^:]+):.*## (.*)$$/\1\t\2/' | awk -F '\t' '{ printf "  %-20s %s\n", $$1, $$2 }'
	@echo
	@echo "Variables:"
	@printf "  %-20s %s\n" "LOCAL_BIN" "$(LOCAL_BIN)"
	@printf "  %-20s %s\n" "BREW_APP" "$(BREW_APP)"
	@printf "  %-20s %s\n" "CODESIGN_IDENTITY" "$(CODESIGN_IDENTITY)"

init: ## Install build dependencies (Brewfile) and the Swift toolchain from .swift-version
	brew bundle --file="$(CURDIR)/Brewfile"
	swiftly list > /dev/null 2>&1 || swiftly init --assume-yes --skip-install --no-modify-profile
	swiftly install --assume-yes "$$(cat .swift-version)"

build-debug.sh: ## Build the debug build to .debug
	./build-debug.sh

test.sh: ## Build, test, lint, and fail on uncommitted files
	./test.sh

swift-test.sh: ## Run the Swift tests
	./swift-test.sh

format.sh: ## Format the code
	./format.sh

lint.sh: ## Lint the code
	./lint.sh

# Run a local release build in front of the brew install (brew cask stays installed)
LOCAL_BIN ?= $(HOME)/.local/bin
BREW_APP ?= /Applications/AeroSpace.app
# Falls back to ad-hoc signing ("-") when the self-signed certificate is missing (Accessibility must then be re-granted after each rebuild)
CODESIGN_IDENTITY ?= $(shell security find-identity -p codesigning | grep -q aerospace-codesign-certificate && echo aerospace-codesign-certificate || echo -)

.PHONY: install-local use-local uninstall-local restart-aerospace

install-local: ## Build to .local-release, then use-local
	./script/build-local.sh --codesign-identity "$(CODESIGN_IDENTITY)"
	$(MAKE) use-local

use-local: ## Link the local CLI into LOCAL_BIN and restart AeroSpace from .local-release
	mkdir -p "$(LOCAL_BIN)"
	ln -sf "$(CURDIR)/.local-release/aerospace" "$(LOCAL_BIN)/aerospace"
	$(MAKE) restart-aerospace APP="$(CURDIR)/.local-release/AeroSpace.app"

uninstall-local: ## Remove the local CLI link and restart the brew app (BREW_APP)
	rm -f "$(LOCAL_BIN)/aerospace"
	$(MAKE) restart-aerospace APP="$(BREW_APP)"

restart-aerospace: ## Quit AeroSpace, then open APP=<path to AeroSpace.app>
	@test -n "$(APP)" || { echo "Set APP=<path to AeroSpace.app>" >&2; exit 1; }
	osascript -e 'quit app "AeroSpace"' || true
	while pgrep -x AeroSpace > /dev/null; do sleep 0.2; done
	open "$(APP)"
