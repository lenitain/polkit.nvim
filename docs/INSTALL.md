# Installing polkit.nvim

This document covers obtaining, installing, configuring, verifying, updating
and removing the plugin. `polkit.nvim` is a frontend; it needs a running
`polkit-agentd` in the same login session. Paths in commands are relative to
the repository root unless stated otherwise.

## Requirements

- Neovim 0.10 or newer. The test matrix covers 0.10, 0.11, 0.12 and nightly.
- `polkit-agentd`, installed and started as described in its
  [install guide](https://github.com/lenitain/polkit-agentd/blob/main/docs/INSTALL.md).
- A terminal emulator that the daemon can start. The daemon starts the UI
  command without a terminal, so a bare `nvim` command will not have a window.
- A plugin manager, or a manual package directory. The plugin has no compiled
  artifacts and no build step.

The plugin uses `vim.json`, `vim.base64` and `vim.uv`; all are available in
Neovim 0.10.

## How the plugin gets loaded

`polkit-agentd` starts a fresh Neovim process for each request. That process
loads your Neovim configuration, so the plugin must be loadable at startup, or
the daemon's `ui.command` must load it explicitly.

The simplest setup is a non-lazy plugin. If your plugin manager lazy-loads
`polkit.nvim` on an event or command, the daemon's default command
`require('polkit').run()` will fail before the plugin exists. Either mark the
plugin non-lazy or use `lazy.load` in `ui.command`.

## Install with lazy.nvim

Use `lazy = false` so the plugin is loaded when the daemon starts Neovim:

```lua
{
  "lenitain/polkit.nvim",
  lazy = false,
  opts = {
    -- optional display switches; see docs/SPEC.md
  },
}
```

`opts` is passed to `setup()`. If the spec has no `config` function, lazy calls
`setup(opts)` automatically. A custom `config` function must call
`require("polkit").setup(opts)` itself.

If you prefer lazy loading, keep the plugin lazy and load it in the daemon's UI
command:

```toml
[ui]
command = [
  "<terminal>",
  "nvim",
  "-c",
  "lua require('lazy').load({ plugins = { 'polkit.nvim' } }); require('polkit').run()",
]
```

## Install with vim-plug

```vim
Plug 'lenitain/polkit.nvim'
```

Then run `:PlugInstall`. vim-plug loads the plugin during startup, which is what
the daemon's default command expects.

## Install as a native package

Neovim loads packages under `pack/*/start` at startup:

```sh
git clone https://github.com/lenitain/polkit.nvim \
  ~/.local/share/nvim/site/pack/polkit/start/polkit.nvim
```

The `plugin/polkit.lua` file defines `:PolkitUI`; `require("polkit")` is
available after startup. This layout works without a plugin manager.

For a one-off manual test without a package directory:

```sh
nvim --cmd 'set runtimepath+=/path/to/polkit.nvim' \
  -c 'lua require("polkit").run()'
```

The `--cmd` must run before plugin loading so `plugin/polkit.lua` is sourced.

## Configure the daemon

The daemon's `ui.command` must start a terminal and then Neovim. For example,
with `foot` and a non-lazy plugin:

```toml
# ~/.config/polkit-agentd/config.toml
[ui]
command = [
  "foot",
  "nvim",
  "-c",
  "lua require('polkit').run()",
]
```

Replace `foot` with your terminal and check its command syntax. Some terminals
need `-e` before the program; others take the program directly.

If the daemon's environment does not have `nvim` on `PATH`, use the absolute
path to the Neovim binary. The same applies to the terminal.

The daemon sets `POLKIT_AGENTD_SOCKET` on the UI process. The terminal must
pass that variable through. A terminal server or multiplexer that was started
before the daemon, or that keeps its own environment, will not have it; pass the
client environment or restart the server from the current session.

After changing `ui.command`, restart the daemon:

```sh
systemctl --user restart polkit-agentd.service
```

If the daemon starts from the session startup, log out and back in, or stop and
restart the process.

## Configure the plugin

`setup()` is optional; the defaults produce the compact display. With a
non-lazy plugin manager:

```lua
require("polkit").setup({
  show_cwd = true,
  hooks = {
    on_done = function(result, message)
      -- result is "success", "failure", "cancelled" or "error"
    end,
  },
})
```

Each `setup()` call starts from the defaults; omitted keys return to their
default values. Unknown keys and non-boolean values are ignored with a warning.
The complete switch list and hook contract are in [SPEC.md](SPEC.md).

The daemon-spawned Neovim loads your configuration, so the same `setup()` call
applies to each request. `:PolkitUI` in an existing editor uses the same
configuration.

## Verify

In a normal editor:

```vim
:checkhealth polkit
```

It should report Neovim 0.10 or newer, the required Lua modules, a loadable
plugin and whether lazy.nvim is available. In a normal editor,
`POLKIT_AGENTD_SOCKET` is expected to be unset; the health check reports that as
information, not an error.

To test the real path, run from the graphical session:

```sh
pkexec true
```

The configured frontend should open. If no window appears, check the daemon log
and the UI command. A text prompt in the terminal means polkitd did not reach
this agent.

For protocol work without registering the daemon:

```sh
# terminal 1
polkit-agentd --no-register --session-id 3 --ui-command /bin/true

# terminal 2
export POLKIT_AGENTD_SOCKET="$XDG_RUNTIME_DIR/polkit-agentd/ui.sock"
nvim --clean --cmd 'set runtimepath+=/path/to/polkit.nvim' -c 'PolkitUI'
```

The daemon waits for the UI connection. A test client must then call
`BeginAuthentication`; the daemon repository contains `tests/call_begin.py` and
`tests/e2e.sh` for a private-bus test.

`:PolkitUI` runs the UI inside the current editor with `exit = false`. It does
not change your `shada` or `history` options. Use the daemon-spawned per-request
process for real authentication.

## Update

Update the plugin with your plugin manager, or pull the package directory:

```sh
git -C ~/.local/share/nvim/site/pack/polkit/start/polkit.nvim pull
```

The daemon starts a new Neovim process for each request, so a plugin update is
picked up by the next request without restarting the daemon. Restart the daemon
only if you changed `ui.command` or the daemon itself.

After updating, run `:checkhealth polkit` and, if the protocol changed, check
the daemon and plugin versions together.

## Uninstall

1. Remove the plugin entry from your plugin manager and update it, or delete
   the package directory:

   ```sh
   rm -rf ~/.local/share/nvim/site/pack/polkit/start/polkit.nvim
   ```

2. Remove any `require("polkit").setup(...)` call from your Neovim
   configuration.
3. Point the daemon at another frontend, or stop and remove the daemon. If you
   remove the daemon, restore the previous polkit agent first.
4. Remove any reference to the deprecated `bin/polkit-nvim-ui` shim from
   `ui.command`.

The plugin has no data directory, cache, database or daemon-side state to
remove. Authentication state lives in `polkit-agentd` and ends with the
request.

## Package managers

There is no standalone package for `polkit.nvim`; Neovim plugins are installed
through a plugin manager or a package directory. A distribution package should
place the repository files in a directory on Neovim's `runtimepath` and should
not run a build step.

The plugin does not depend on LuaRocks, a compiler or a native library.

## Development

```sh
just check        # stylua --check, unit suite and UI contract
just test         # unit and fake-daemon suite
just ui-test      # real-terminal contract test (requires `script`)
just format       # rewrite files with stylua
NVIM=/path/to/nvim just test
```

Without `just`:

```sh
stylua --check .
nvim --headless -u NONE -l tests/run.lua
nvim --headless -u NONE -l tests/ui_contract.lua
```

The unit suite starts a fake daemon on a temporary Unix socket and covers the
happy path, retry, cancellation, missing identities, malformed messages and
invalid payloads. The UI contract test starts a second Neovim process and
attaches a real terminal UI through `nvim --server ... --remote-ui`; it checks
native mode and cursor behavior that headless Neovim cannot reproduce.

## Troubleshooting

| Symptom                                          | Action                                                                                                                           |
| ------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------- |
| `POLKIT_AGENTD_SOCKET is not set`                | The plugin was started outside the daemon. Use `:PolkitUI` only for manual tests, or let the daemon start Neovim.                |
| `module 'polkit' not found`                      | The plugin is not on `runtimepath`, or it is lazy-loaded and the UI command does not load it. Use `lazy = false` or `lazy.load`. |
| A bare Neovim opens without a window             | Use a terminal wrapper in `ui.command`; the daemon gives the child no terminal.                                                  |
| UI starts but cannot connect                     | The terminal did not inherit `POLKIT_AGENTD_SOCKET`; check the terminal server environment.                                      |
| No prompt after `pkexec`                         | Check that `polkit-agentd` registered and that no other agent owns the session.                                                  |
| Plugin works in the editor but not in the daemon | Compare `:checkhealth polkit` in both processes. A normal editor has no socket; the daemon-spawned process should.               |
| Secret input behaves unexpectedly                | See the limits in [SPEC.md](SPEC.md); secret prompts use a private undo history and disable macro recording.                     |
