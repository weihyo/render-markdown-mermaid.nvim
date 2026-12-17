.PHONY: check install test integration terminal

NVIM ?= nvim
export NVIM
HEADLESS = "$(NVIM)" --headless -u NONE -i NONE -n -l

check:
	hk check --all --check
	$(MAKE) test

# Installation is explicit. No test or rendering target downloads a module.
install:
	$(HEADLESS) scripts/install.lua

test:
	$(HEADLESS) tests/run.lua

integration:
	NVIM_TEST_DEBOUNCE=0 $(HEADLESS) tests/integration.lua
	NVIM_TEST_DEBOUNCE=450 $(HEADLESS) tests/integration.lua

terminal:
	python3 tests/terminal.py
