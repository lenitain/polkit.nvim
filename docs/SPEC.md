# polkit.nvim user guide

`polkit.nvim` is the Neovim prompt for
[`polkit-agentd`](https://github.com/lenitain/polkit-agentd). The daemon owns
the polkit registration, the cookie, the PAM conversation and the retry state.
The plugin shows the request, collects your response and sends it to the
daemon.

```
polkitd ──BeginAuthentication──▶ polkit-agentd ──▶ helper ──▶ PAM
                                      │
                                      │ JSON over a Unix socket
                                      ▼
                                  polkit.nvim
```

This guide describes what you will see in Neovim and how to respond. For
installation, see [INSTALL.md](INSTALL.md); for the wire protocol, see
[protocol v1](https://github.com/lenitain/polkit-agentd/blob/main/docs/PROTOCOL.md).

## Before you start

You need:

- Neovim 0.13 or newer;
- a running `polkit-agentd` in the same login session;
- the plugin installed and loadable when the daemon starts Neovim.

The daemon starts a new Neovim process for each authentication request. The
plugin does not start itself and does not run as a background service. It needs
a terminal wrapper in the daemon's `ui.command`, because the daemon starts the
command without a terminal.

`:PolkitUI` runs the prompt inside your current editor for manual testing. It
needs `POLKIT_AGENTD_SOCKET` and a running daemon. It does not change your
`shada` or `history` options; use the daemon-spawned process for real
authentication.

## The prompt

The prompt has two parts:

```
┌─────────────────────────────────────────────┐
│ Authentication Required                     │
│ Authentication is required to ...           │
│ Action: org.freedesktop.policykit.exec      │
│ Caller: pkexec true (pid 1234)              │
│ Details                                     │
│   polkit.caller-pid = 1234                  │
│ Authenticate as                             │
│   * lenitain (uid 1000)                     │
│ Attempt 1/3                                 │
│                                             │
│ Password:                                   │  information, read-only
├─────────────────────────────────────────────┤
│ ********                                    │  response, one line
└─────────────────────────────────────────────┘
```

The upper buffer shows the request: the localized message, action, caller and
subject processes, details, identities and attempt count. It is read-only.

The lower buffer is a one-line response field. It is normally editable and is
focused in insert mode when a prompt starts. The exact fields shown can be
changed with `setup()`.

If other requests are waiting, the prompt may show how many are queued.

## Authenticating

Type your response on the lower line. Password prompts show one `*` per typed
character. Visible prompts, such as a login name, show the text normally.

Submit the response with `:w` or `:wq`. An empty response is valid; it submits
an empty value, which is different from cancelling. `Enter` does not submit and
does not create a second line. `Esc` returns to normal mode.

When the information buffer is focused, `i`, `a`, `I` and `A` move to the
response buffer and enter insert mode with the corresponding native target.

The response line uses Neovim's normal editing behavior for visible prompts:
normal and insert mode editing, visual selections, registers, macros and Ex
commands work. The response is one line; `o`, `O` and line-adding Ex commands
do not create a second line, and a paste that introduces a newline is reverted.

If several identities are offered, the prompt shows `Authenticate as [1]:`.
Type the number of the identity and submit it. Empty, invalid or out-of-range
input selects the first identity. If only one identity is offered, the plugin
selects it for you.

After you submit, the information buffer shows `Waiting for authentication…`
until PAM returns a result. The prompt stays open for the PAM result and, after
a wrong password, the next attempt.

## Cancelling

Use `:q` or `:q!`, or close the prompt window. Cancellation works both while
you are typing and while the daemon is waiting for PAM. The prompt closes and
the application receives a cancellation result.

The response buffer abbreviates `:q` to `:q!`, so an edited response does not
trigger an unsaved-changes prompt. An empty response is not a cancellation;
submit it with `:w` when it is the value you want.

## Wrong password and retries

A wrong password shows the PAM error and asks again. The prompt shows the
current attempt, for example `Attempt 2/3`.

The maximum number of attempts is set by the daemon, three by default. After
the last failed attempt, the prompt closes with a failure result and the
application is told that the action was not authorized. Cancelling does not
count as a failed attempt.

The daemon does not cache passwords.

## If something goes wrong

- If the plugin cannot find `POLKIT_AGENTD_SOCKET`, it reports an error. Start
  Neovim from the daemon's UI command, or set up the socket for `:PolkitUI`.
- If the daemon closes the connection, the prompt shows an error and closes.
- If the prompt cannot start or cannot connect, the request fails and the
  daemon logs the cause. Check the daemon log and the daemon's `ui.command`.
- If the plugin is not loaded in the daemon-spawned Neovim, use `lazy = false`
  or load it explicitly in `ui.command`. See [INSTALL.md](INSTALL.md).

`:checkhealth polkit` reports the Neovim version, required Lua modules, socket
state and whether lazy.nvim is available. A missing `POLKIT_AGENTD_SOCKET` is
normal in an editor that was not started by the daemon.

## Configuration

`setup()` is optional; the defaults show the compact prompt. Each call starts
from the defaults, so an omitted key returns to its default value. Unknown keys
and non-boolean values are ignored with a warning.

| Switch | Default | What it shows |
| --- | --- | --- |
| `show_title` | `true` | `Authentication Required` heading |
| `show_message` | `true` | polkit's localized message |
| `show_action_id` | `true` | `Action:` line |
| `show_request_id` | `false` | daemon request id |
| `show_caller` | `true` | caller process line |
| `show_subject` | `true` | subject process line |
| `show_cwd` | `false` | caller and subject working directory |
| `show_parents` | `false` | caller and subject parent processes |
| `show_details` | `true` | details dictionary |
| `show_identities` | `true` | identity list |
| `show_identity_kind` | `false` | identity kind suffix |
| `show_attempt` | `true` | `Attempt N/M` line |
| `show_pending` | `true` | pending request count |
| `use_prompt_attempt` | `false` | take the attempt number from each PAM prompt |

`show_cwd` and `show_parents` only add lines for a caller or subject that is
shown. `show_pending` only adds a line when requests are waiting.

The plugin also accepts lifecycle hooks:

| Hook | When | Arguments |
| --- | --- | --- |
| `on_request` | after the request is displayed, before identity selection | request table |
| `on_prompt` | before each PAM prompt is read | prompt table |
| `on_done` | when the request ends, including cancellation and errors | result, message |

Hooks default to no-ops. An error raised by a hook is reported with
`vim.notify` and does not stop authentication. Unknown hook names and
non-function values are ignored with a warning.

With lazy.nvim, put the same table in `opts`. lazy calls `setup(opts)`
automatically unless the spec has a custom `config` function; in that case,
call `require("polkit").setup(opts)` yourself.

The daemon-spawned prompt loads your Neovim configuration, so the same
`setup()` call applies to each request. `:PolkitUI` also uses the current
configuration.

## Secret prompts

Password prompts show one `*` per character. The real characters are stored in
Lua memory, outside the buffer. Typed characters are intercepted before
insertion; text from paste, registers, completion or Ex commands is captured
from the buffer change and masked.

The real value does not persist in the buffer, Vim's undo history or a
register. The prompt does not use a swap file or undofile, and the
daemon-spawned process disables ShaDa and command-line history.

Secret prompts keep undo and repeat state in the plugin. `u`, normal-mode
`<C-R>` and `.` work on the real value while the buffer shows `*`. Visual yank
copies the visible stars. Macro recording is disabled while the prompt is
active; replaying an existing macro still works.

The model covers password prompts only. Pasting a register captured from a
masked line inserts the visible stars; the hidden characters were never in the
register.

## Health

`:checkhealth polkit` reports:

- Neovim 0.13 or newer;
- `vim.json`, `vim.base64` and `vim.uv` availability;
- `POLKIT_AGENTD_SOCKET` presence, path type and socket mode;
- whether the plugin is loadable;
- whether lazy.nvim is available.

The socket check is informational in a normal editor. A missing
`POLKIT_AGENTD_SOCKET` is expected outside a daemon-spawned prompt; a set but
missing path is an error.

## Limits

- One request is handled at a time; the daemon serializes requests.
- Identity is chosen once per request. Changing it after the first prompt is
  not supported.
- The response is one line.
- Secret prompts use the plugin's private undo and repeat state, and macro
  recording is disabled during them.
- Action descriptions are not fetched. The prompt shows the message, action id
  and details supplied by polkitd.
- Persistent frontend connections are not available in this protocol version.

## For developers

The plugin implements version 1 of the
[daemon protocol](https://github.com/lenitain/polkit-agentd/blob/main/docs/PROTOCOL.md).
The UI model, module boundaries and planned work are in
[DESIGN.md](DESIGN.md).
