NVIM ?= nvim
MINI_VERSION ?= v0.17.0
TEST_INIT := tests/minimal_init.lua

.PHONY: deps test test-unit test-functional test-integration test-visual lint format docs check

deps: deps/mini.nvim

deps/mini.nvim:
	git clone --depth 1 --branch $(MINI_VERSION) https://github.com/nvim-mini/mini.nvim $@

# Unit + functional specs (mini.test, child Neovim per case).
test: deps
	$(NVIM) --clean --headless -u $(TEST_INIT) -l scripts/test.lua

test-unit: deps
	$(NVIM) --clean --headless -u $(TEST_INIT) -l scripts/test.lua unit

test-functional: deps
	$(NVIM) --clean --headless -u $(TEST_INIT) -l scripts/test.lua functional

# A file or a substring: make test-file FILE=tests/unit/test_raster.lua
test-file: deps
	$(NVIM) --clean --headless -u $(TEST_INIT) -l scripts/test.lua $(FILE)

# Real terminal (PTY + emulator) scenarios through herdr.
test-integration:
	tests/integration/herdr/run.sh

# Ghostty screenshots compared with goldens (macOS, local only).
test-visual:
	tests/visual/ghostty/run.sh

lint:
	stylua --check lua plugin tests scripts
	selene lua plugin

format:
	stylua lua plugin tests scripts

docs:
	$(NVIM) --clean --headless -c 'helptags doc' -c 'qa!'

check: lint test docs
	git diff --exit-code -- doc/tags
