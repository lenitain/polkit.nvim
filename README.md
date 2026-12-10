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

| Switch               | Default | Effect                               |
| -------------------- | ------- | ------------------------------------ |
| `show_title`         | true    | `Authentication Required` heading    |
| `show_message`       | true    | polkit's localized message           |
| `show_action_id`     | true    | `Action:` line                       |
| `show_request_id`    | false   | daemon request id                    |
| `show_caller`        | true    | caller process line                  |
| `show_subject`       | true    | subject process line                 |
| `show_cwd`           | false   | caller and subject working directory |
| `show_parents`       | false   | caller and subject parent processes  |
| `show_details`       | true    | details dictionary                   |
| `show_identities`    | true    | identity list                        |
| `show_identity_kind` | false   | identity kind suffix                 |
| `show_attempt`       | true    | `Attempt N/M` line                   |
| `show_pending`       | true    | pending request count                |
| `use_prompt_attempt` | false   | take attempts from `prompt` messages |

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

The information buffer shows:

- polkit's localized message and the action id;
- the raw `details` dictionary;
- the caller and subject command lines, falling back to `exe` or `comm`, when
  the daemon could read `/proc`;
- the offered identities and the current attempt (`attempt N/3`).

The request information and the response are separate buffers. The information
buffer is read-only and shows the prompt label; the response buffer is a
one-line, normally editable buffer below it. The prompt hides statuslines while
it is open, so the two buffers stay adjacent when a statusline plugin loads
lazily. The UI starts in insert mode on the response buffer.

- `Esc` returns to normal mode; `:w` or `:wq` submits the current response. An
  empty response is valid and is distinct from cancelling. The UI stays open
  after the write to show the PAM result and the next prompt.
- `:q` or `:q!` cancels the request. `:q` also cancels while the UI is waiting
  for the daemon to finish a PAM conversation. The UI buffers abbreviate `:q`
  to `:q!`, so an edited response has no unsaved-changes prompt.
- On the information buffer, `i`, `a`, `I` and `A` focus the response buffer
  and enter insert mode with the corresponding native target.
- On the response buffer, the usual normal and insert mode editing works:
  `i`, `a`, `I`, `A`, `x`, `dd`, `D`, `C`, visual selections, visual yank,
  macros and Ex commands. The information buffer stays read-only.
- `Enter` does not submit and does not create a second line. `Ctrl-U` deletes
  to the start of the line; `Ctrl-W` deletes the word before the cursor;
  backspace and `Del` edit at the cursor.
- Secret prompts display one `*` per character. Typed characters are recorded
  outside the buffer and never inserted into it. Text introduced by paste,
  registers, completion or Ex commands is captured by the buffer change sync
  and written back as `*`.
- Secret prompts keep a private in-memory undo history: `u`, normal-mode
  `<C-R>` (redo) and `.` operate on the real value while the buffer shows `*`.
- Visual yank copies the visible content. On secret prompts it copies `*`; the
  real characters are not available to Vim registers.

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

`:PolkitUI` runs the UI inside your editor. Unlike the daemon-spawned
per-request process, it does not change your `shada` or `history` options; use
the daemon path for real authentication.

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
- For secret prompts, the real password lives in Lua memory. The response
  buffer, Vim's undo history and Vim registers only contain the `*` mask.
- Passwords are base64-encoded for the local socket and never written to a
  file, swap file, register, history or log.
- The per-request UI process disables ShaDa and command-line history
  (`shada=`, `history=0`), so Ex commands typed on the response line are not
  persisted.
- The information and response buffers are `acwrite` scratch buffers.
  `BufWriteCmd` handles `:w` and `:wq`, so the response never touches a file.
  They use `swapfile=false` and `bufhidden=wipe`; the response buffer also uses
  `undolevels=-1` for secret prompts.
- Typed characters are intercepted with `InsertCharPre`; secrets are only
  rendered as `*` and never inserted into the buffer. `TextChanged`/`on_bytes`
  capture text introduced by paste, registers, completion or Ex commands and
  write the mask back.
- Secret prompts use a private in-memory history for `u`, normal-mode `<C-R>`
  and `.`; Vim undo is disabled on the response buffer. Visual yank copies `*`,
  not the real value.
- Macro recording is stopped and cleared while a secret prompt is active, so
  typed secret keys cannot enter a register. Replaying an existing macro stays
  native.
- The UI does not use `inputsecret()` because that cannot distinguish an empty
  response from cancellation.

## Limitations

- One request at a time; the daemon serializes requests.
- Changing identity after the first prompt is not implemented.
- The response is one line. `Enter`, `o`, `O` and line-adding Ex commands do
  not create new lines; a paste or Ex command that introduces a newline is
  reverted.
- Secret prompts keep undo and repeat state in the plugin instead of Vim's
  buffer undo. Pasting a register that was captured from a masked line inserts
  the visible stars; the hidden characters are not available to Vim registers.
- Macro recording is disabled during secret prompts; replaying an existing
  macro still works.
- Action descriptions are not fetched; the UI shows the message, action id and
  details supplied by polkitd.

## Development

```sh
just check        # stylua --check ., the unit suite and the UI contract
just test         # unit and fake-daemon suite
just ui-test      # real terminal contract test (requires `script`)
just format       # rewrite files with stylua
NVIM=/path/to/nvim just test
```

Without `just`:

```sh
stylua --check .
nvim --headless -u NONE -l tests/run.lua
nvim --headless -u NONE -l tests/ui_contract.lua
```

The unit suite starts a fake daemon on a temporary Unix socket and exercises
the happy path, retry, cancellation, missing identities, malformed messages and
invalid payloads, in addition to protocol, validation, secret-buffer, session,
rendering and input checks. The UI contract test starts a second nvim process,
attaches a real terminal UI through `nvim --server ... --remote-ui`, and checks
the native mode and cursor behavior that headless nvim cannot reproduce. CI runs
both on Neovim 0.10, 0.11, 0.12 and nightly, plus a separate StyLua job.

The Lua modules are split by responsibility:

```
lua/polkit/init.lua           public run()/setup() entry point
lua/polkit/config.lua         display config, hooks and validation
lua/polkit/protocol.lua       JSON and base64 codec
lua/polkit/validate.lua       daemon message validation
lua/polkit/health.lua         :checkhealth polkit
lua/polkit/ui/init.lua        internal UI namespace
lua/polkit/ui/buffer.lua      scratch buffer creation
lua/polkit/ui/surface.lua     information and response buffers/windows
lua/polkit/ui/highlights.lua  highlight groups and namespace
lua/polkit/ui/transport.lua   Unix socket framing and writes
lua/polkit/ui/client.lua      controller and process lifetime
lua/polkit/ui/session.lua     protocol state machine and hooks
lua/polkit/ui/secret.lua      mask/value synchronization and private history
lua/polkit/ui/input.lua       prompt reader and focus handling
lua/polkit/ui/render.lua      information model and presentation
```

## License

MIT
