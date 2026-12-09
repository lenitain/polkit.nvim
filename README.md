# polkit.nvim

The nvim frontend for [`polkit-agentd`](https://github.com/lenitain/polkit-agentd).

`polkit-agentd` is the resident polkit authentication agent. It owns the D-Bus
registration, the polkit cookie, the `polkit-agent-helper-1` conversation and
the retry state. This plugin is only the UI: it connects to the daemon's Unix
socket, renders the request in a scratch buffer, collects the password, and
sends it back.

It is not a standalone polkit agent. Without `polkit-agentd`, this plugin has
nothing to connect to.

```
polkitd ──BeginAuthentication──▶ polkit-agentd ──▶ helper ──▶ PAM
                                      │
                                      │ JSON protocol over a Unix socket
                                      ▼
                                  polkit.nvim
```

## Requirements

- Neovim 0.10 or newer.
- A running `polkit-agentd` in the same login session.

The plugin uses `vim.json`, `vim.base64` and `vim.uv`, which are available in
Neovim 0.10 and newer.

## Install

Install and start `polkit-agentd` first. Its UI command should point at
`bin/polkit-nvim-ui`:

```toml
# ~/.config/polkit-agentd/config.toml
[ui]
command = ["<terminal>", "polkit-nvim-ui"]
```

The daemon starts the command without a terminal, and `polkit-nvim-ui` runs
Neovim, so `<terminal>` is the command that runs a program in a new terminal
window. The UI process must inherit `POLKIT_AGENTD_SOCKET` from the daemon; a
terminal client that reuses a server's environment needs its own option to pass
the client environment through. Put `bin/polkit-nvim-ui` on `PATH`, or use its
absolute path. The script starts nvim with your configuration, prepends this
repository to `runtimepath`, and calls `require("polkit").run()`.

The plugin itself needs no `setup()`:

```lua
{
  "lenitain/polkit.nvim",
  lazy = false,
}
```

No plugin starts automatically; the daemon launches the UI per request.

## Health

`:checkhealth polkit` reports the Neovim version, the UI socket state and
whether `polkit-nvim-ui` is on `PATH`. The socket check is only meaningful in a
process started by the daemon; a normal editor session has no
`POLKIT_AGENTD_SOCKET`.

## Window

The daemon starts `polkit-nvim-ui` once per request, and the UI exits when the
request ends. Window placement is a compositor setting; the daemon and the
plugin do not require a window rule. If the terminal can set a dedicated app id
or class, compositor rules can use it to float or center the prompt.

## UI

The request buffer shows:

- polkit's localized message and the action id;
- the raw `details` dictionary;
- the caller and subject command lines, falling back to `exe` or `comm`, when
  the daemon could read `/proc`;
- the offered identities and the current attempt (`attempt N/3`).

The prompt is an input line in the request buffer. The UI stays in normal mode;
`i` enters insert mode on the input line and `Esc` returns to normal mode. The
normal mode indicator shows the current state.

- `i` enters insert mode on the input line.
- `Enter` submits the line. An empty line is a valid empty response and is
  distinct from cancelling.
- `Esc` in insert mode returns to normal mode; `Esc` or `q` in normal mode
  cancels the request.
- `Ctrl-U` clears the line; `Ctrl-W` deletes a word; backspace edits.
- Secret prompts mask every character with `*`; typed characters are recorded
  outside the buffer and never inserted into it.

A wrong password shows the PAM error and asks again, up to 3 attempts. The
daemon does not cache passwords. The UI closes when the daemon sends `done` or
`cancel_request`.

### Highlights

The buffer uses these groups. Override them in a colorscheme or with
`vim.api.nvim_set_hl`.

| Highlight      | Default      |
| -------------- | ------------ |
| `PolkitTitle`  | `Title`      |
| `PolkitLabel`  | `Identifier` |
| `PolkitValue`  | `Normal`     |
| `PolkitError`  | `ErrorMsg`   |
| `PolkitInfo`   | `MoreMsg`    |
| `PolkitMuted`  | `Comment`    |
| `PolkitPrompt` | `Question`   |

## Manual testing

`polkit-agentd` exports the agent object and starts the UI. For development you
can connect the UI manually to a daemon in `--no-register` mode:

```sh
# terminal 1
polkit-agentd --no-register --session-id 3 --ui-command /bin/true
# the daemon prints the socket path; export it
export POLKIT_AGENTD_SOCKET="$XDG_RUNTIME_DIR/polkit-agentd/ui.sock"

# terminal 2
nvim --clean --cmd 'set runtimepath+=/path/to/polkit.nvim' -c 'PolkitUI'
```

Then call the daemon's `BeginAuthentication` from a test client. The daemon
repository contains `tests/e2e.sh` and `tests/fake_ui.py` for a complete
private-bus test.

## Protocol

The wire protocol is documented in the daemon repository at
`polkit-agentd/docs/protocol.md`, version 1. This plugin implements:

- `hello`
- `auth_request`
- `select_identity`
- `prompt`
- `respond` (base64)
- `info`
- `error`
- `cancel`
- `cancel_request`
- `done`

## Security

- The UI socket is user-only and peer-uid checked by the daemon.
- The polkit cookie is never sent to this plugin.
- Passwords are read outside the buffer, base64-encoded for the local socket,
  and never written to a file, swap file, register, history or log.
- The request buffer is a `nofile` scratch buffer with `swapfile=false`,
  `undolevels=-1` and `bufhidden=wipe`.
- Typed characters are intercepted with `InsertCharPre`; secrets are only
  rendered as `*` and never inserted into the buffer. The UI does not use
  `inputsecret()` because that cannot distinguish an empty response from
  cancellation.

## Limitations

- One request at a time; the daemon serializes requests.
- Changing identity after the first prompt is not implemented.
- The input reader is intentionally small and handles the common keys; exotic
  key sequences are ignored.
- Action descriptions are not fetched; the UI shows the message, action id and
  details supplied by polkitd.

## Development

```sh
just check        # stylua --check . and the test suite
just format       # rewrite files with stylua
```

Without `just`:

```sh
stylua --check .
nvim --headless -u NONE -l tests/run.lua
```

The tests start a fake daemon on a temporary Unix socket and run one full
exchange in addition to protocol, input-editor, session and rendering checks.
CI runs the suite on Neovim 0.10, 0.11, 0.12 and nightly, plus a separate StyLua
job.

The Lua modules are split by responsibility:

```
lua/polkit/init.lua          public run() entry point
lua/polkit/protocol.lua      JSON and base64 codec
lua/polkit/health.lua        :checkhealth polkit
lua/polkit/ui/client.lua     socket transport and process lifetime
lua/polkit/ui/session.lua    protocol state machine
lua/polkit/ui/input.lua      line editor and keyboard loop
lua/polkit/ui/render.lua     buffer model and presentation
```

Interactive input is still exercised by the daemon repository's fake UI and
e2e script.

## License

MIT
