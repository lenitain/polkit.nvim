default: check

# Format the Lua sources and tests.
format:
	stylua .

# Check formatting without changing files.
lint:
	stylua --check .

# Run the unit and fake-daemon tests against the nvim in PATH, or NVIM=...
test:
	${NVIM:-nvim} --headless -u NONE -l tests/run.lua

# Run the real-terminal contract test. Requires a POSIX pty (`script`).
ui-test:
	${NVIM:-nvim} --headless -u NONE -l tests/ui_contract.lua

check: lint test ui-test
