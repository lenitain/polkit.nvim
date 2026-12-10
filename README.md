# polkit.nvim

The Neovim frontend for [`polkit-agentd`](https://github.com/lenitain/polkit-agentd).

`polkit-agentd` is the resident polkit authentication agent. It owns the D-Bus
registration, the polkit cookie, the `polkit-agent-helper-1` conversation and
the retry state. This plugin is the dialog: it connects to the daemon's Unix
socket, renders the request, collects the password and sends it back.

```
polkitd ──BeginAuthentication──▶ polkit-agentd ──▶ polkit-agent-helper-1 ──▶ PAM
                                      │
                                      │ JSON over a Unix socket
                                      ▼
                                  polkit.nvim
```

The plugin is not a standalone agent. Without `polkit-agentd`, it has nothing to
connect to.

## Why an editor dialog

A polkit prompt is a short, infrequent interruption. `polkit.nvim` gives it a
dedicated Neovim process with the request context in a buffer: the action, the
localized message, the caller and subject processes, the offered identities and
the current attempt. The response line uses Neovim's normal editing model, so
the keys and Ex commands you already use work.

The daemon starts one UI process per request. Your long-lived editor is not
blocked, and no authentication state survives between requests. The prompt
process exits when the request ends.

## What it looks like

The window has two surfaces. The upper buffer is a read-only view of the
request. The lower buffer is a one-line response field, focused in insert mode.
`Esc` returns to normal mode; `:w` submits; `:q` cancels. An empty response is a
valid response and is distinct from cancelling.

Secret prompts show one `*` per typed character. Typed characters are
intercepted before they enter the buffer; text from paste, registers,
completion or Ex commands is captured and masked. In the daemon-spawned process
the real characters stay in Lua memory and do not persist in the buffer, Vim's
undo history, a register, a swap file or the ShaDa file. The daemon never
caches passwords.

## Status

Version 0.1.0 implements UI protocol version 1 for Neovim 0.13 and newer. It
works without `setup()`; `setup()` only changes display fields and lifecycle
hooks.
The daemon starts the configured UI command per request, so the plugin does not
start itself.

A running `polkit-agentd` in the same login session is required. See the daemon
repository for supported systems and behavior.

The project is MIT licensed.

## Documentation

- [SPEC.md](docs/SPEC.md) is the user guide for the prompt, keys and
  configuration.
- [INSTALL.md](docs/INSTALL.md) covers installation, daemon configuration,
  verification, updating and removal.
- [DESIGN.md](docs/DESIGN.md) explains the UI model, the security boundaries
  and the intended direction.
- [CHANGELOG.md](docs/CHANGELOG.md) records notable changes.
