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

Install and start `polkit-agentd` first. Install this plugin with your Neovim
plugin manager:

```lua
{
  "lenitain/polkit.nvim",
  lazy = false,
  opts = {
    -- optional display switches; see Configuration
  },
}
```

Point the daemon's `ui.command` at Neovim and load the plugin before running the
UI:

```toml
# ~/.config/polkit-agentd/config.toml
[ui]
command = [
  "<terminal>",
  "nvim",
  "-c",
  "lua require('lazy').load({ plugins = { 'polkit.nvim' } }); require('polkit').run()",
]
```

The daemon starts the command without a terminal, so `<terminal>` is the command
that runs a program in a new terminal window. The UI process must inherit
`POLKIT_AGENTD_SOCKET` from the daemon; a terminal client that reuses a server's
environment needs its own option to pass the client environment through. Use the
absolute path to `nvim` if the daemon's environment does not have it on `PATH`.

`lazy.load` makes this work even if the plugin is not loaded at startup.
Without lazy.nvim, install the plugin normally and use
`nvim -c 'lua require("polkit").run()'`.

`bin/polkit-nvim-ui` remains as a deprecated compatibility shim for one
release. It prints the migration command and then starts nvim with the same
lazy path.

The plugin works without `setup()`; call it to enable the optional display
fields (see Configuration).

No plugin starts automatically; the daemon launches the UI per request.

## Health

`:checkhealth polkit` reports the Neovim version, whether the plugin is
loadable, whether lazy.nvim is available, and the UI socket state. The socket
check is only meaningful in a process started by the daemon; a normal editor
session has no `POLKIT_AGENTD_SOCKET`.

## Configuration

Configure the plugin with `setup()`, like other Neovim plugins:

```lua
require("polkit").setup({
  -- shown by default; set to false to hide
  show_title = true,
  show_message = true,
  show_action_id = true,
  show_caller = true,
  show_subject = true,
  show_details = true,
  show_identities = true,
  show_attempt = true,
  show_pending = true,

  -- hidden by default; set to true to show
  show_request_id = false,
  show_identity_kind = false,
  show_cwd = false,
  show_parents = false,
  use_prompt_attempt = false,
})
```

With lazy.nvim, the same table goes in `opts`:

```lua
{
  "lenitain/polkit.nvim",
  lazy = false,
  opts = {
    show_cwd = true,
  },
}
```

lazy calls `setup(opts)` automatically when the spec has no `config` function.
If you add a custom `config = function(_, opts) ... end`, lazy passes `opts` to
that function and does not call `setup()`; call
`require("polkit").setup(opts)` yourself in that case.

The values above are the defaults, so `setup()` is optional. Each `setup()` call
starts from the defaults; settings omitted from the call return to their default
value. The daemon-spawned UI loads your Neovim config, so the same `setup()`
call applies to each request.

| Switch | Default | Effect |
| --- | --- | --- |
| `show_title` | true | `Authentication Required` heading |
| `show_message` | true | polkit's localized message |
| `show_action_id` | true | `Action:` line |
| `show_request_id` | false | daemon request id |
| `show_caller` | true | caller process line |
| `show_subject` | true | subject process line |
| `show_cwd` | false | caller and subject working directory |
| `show_parents` | false | caller and subject parent processes |
| `show_details` | true | details dictionary |
| `show_identities` | true | identity list |
| `show_identity_kind` | false | identity kind suffix |
| `show_attempt` | true | `Attempt N/M` line |
| `show_pending` | true | pending request count |
| `use_prompt_attempt` | false | take attempts from `prompt` messages |

`show_cwd` and `show_parents` only add lines for the caller or subject that is
shown. Unknown keys and non-boolean values are ignored with a warning.

### Hooks

`setup()` also accepts lifecycle hooks:

```lua
require("polkit").setup({
  hooks = {
    on_request = function(request) end,
    on_prompt = function(prompt) end,
    on_done = function(result, message) end,
  },
})
```

- `on_request` runs after the request is rendered and before identity selection.
- `on_prompt` runs before each PAM prompt.
- `on_done` runs for `done`, `cancel_request`, user cancellation, invalid
  messages and transport errors. `result` is one of `success`, `failure`,
  `cancelled` or `error`.

Hooks default to no-ops. Unknown hook names and non-function values are ignored
with a warning; errors raised by a hook are reported with `vim.notify` and do not
stop the authentication flow.

## Window

The daemon starts the configured UI command once per request, and the UI exits
when the request ends. Window placement is a compositor setting; the daemon and
the plugin do not require a window rule. If the terminal can set a dedicated app
id or class, compositor rules can use it to float or center the prompt.

## UI

The request buffer shows:

- polkit's localized message and the action id;
- the raw `details` dictionary;
- the caller and subject command lines, falling back to `exe` or `comm`, when
  the daemon could read `/proc`;
- the offered identities and the current attempt (`attempt N/3`).

The prompt label and the response are separate lines in the request buffer.
The response line starts at column 0, so an empty response is unambiguous. The
UI starts in insert mode. `Enter` does not submit; the response is one line.

- `Esc` returns to normal mode; `:w` or `:wq` submits the current response. An
  empty response is valid and is distinct from cancelling. The UI stays open
  after the write to show the PAM result and the next prompt.
- `:q` or `:q!` cancels the request. `:q` also cancels while the UI is waiting
  for the daemon to finish a PAM conversation.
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
- The request buffer is an `acwrite` scratch buffer. `BufWriteCmd` handles
  `:w` and `:wq`, so the response never touches a file. It uses
  `swapfile=false`, `undolevels=-1` and `bufhidden=wipe`.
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
NVIM=/path/to/nvim just test
```

Without `just`:

```sh
stylua --check .
nvim --headless -u NONE -l tests/run.lua
```

The tests start a fake daemon on a temporary Unix socket and exercise the happy
path, retry, cancellation, missing identities, malformed messages and invalid
payloads, in addition to protocol, validation, input-editor, session, rendering
and real input-keymap checks. CI runs the suite on Neovim 0.10, 0.11, 0.12 and
nightly, plus a separate StyLua job.

The Lua modules are split by responsibility:

```
lua/polkit/init.lua           public run()/setup() entry point
lua/polkit/config.lua         display config, hooks and validation
lua/polkit/protocol.lua       JSON and base64 codec
lua/polkit/validate.lua       daemon message validation
lua/polkit/health.lua         :checkhealth polkit
lua/polkit/ui/init.lua        internal UI namespace
lua/polkit/ui/buffer.lua      scratch buffer lifecycle
lua/polkit/ui/highlights.lua  highlight groups and namespace
lua/polkit/ui/transport.lua   Unix socket framing and writes
lua/polkit/ui/client.lua      controller and process lifetime
lua/polkit/ui/session.lua     protocol state machine and hooks
lua/polkit/ui/input.lua       line editor and keyboard loop
lua/polkit/ui/render.lua      buffer model and presentation
```

## License

MIT
