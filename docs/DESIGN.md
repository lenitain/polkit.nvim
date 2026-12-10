# Design

This document explains the UI model behind `polkit.nvim` and the direction of
the frontend. User-facing behavior is in [SPEC.md](SPEC.md); the daemon protocol
is
[protocol v1](https://github.com/lenitain/polkit-agentd/blob/main/docs/PROTOCOL.md).

## Problem

`polkit-agentd` owns D-Bus registration, the polkit cookie, the helper
conversation, retries and cancellation. The plugin is a frontend for that
daemon.

```
polkitd ──BeginAuthentication──▶ polkit-agentd ──▶ helper ──▶ PAM
                                      │
                                      │ JSON over a Unix socket
                                      ▼
                                  polkit.nvim
```

The design question is how an editor should show an authentication request
without becoming the agent, and how it should handle secrets while keeping
Neovim's editing behavior. Desktop polkit agents already serve users who want a
GUI prompt; this frontend exists for users who want the prompt in the editor.
Both can use the same daemon.

## Goals

- A short, dedicated prompt with the request context in a buffer.
- The normal daemon path keeps the long-lived editor unblocked and free of
  authentication state.
- Neovim's native editing model for the response.
- The real password does not persist in the buffer, registers, undo history,
  swap files or ShaDa in the daemon-spawned process.
- No D-Bus, helper or polkit logic in the plugin.
- Newer daemons remain usable: validate known messages and ignore unknown
  message types.
- No automatic startup. The daemon starts one UI process per request, and
  `:PolkitUI` is the explicit manual entry point.

The plugin is not a standalone polkit agent, a password manager or a
general-purpose secret editor.

## UI model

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

The information buffer is read-only; the response buffer is normally editable.
They are separate because `modifiable` is a buffer option. Keeping the request
view read-only lets the response use Vim's editing model without turning the
whole display into an editable scratch area.

The plugin uses the current window for the information surface and a one-line
split for the response. It does not create a floating window; window placement
stays a compositor or terminal setting.

## Decisions

| Decision                                      | Why                                                                                                                                  | Tradeoff                                   |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------ |
| One Neovim process per request                | Dedicated window, no state shared between requests, per-request history isolation                                                    | Process startup for each prompt            |
| Native one-line response buffer               | Empty response and cancellation stay distinct; native editing works                                                                  | One-line editing constraints               |
| Secret mask in the buffer, value in Lua       | Typed characters never enter the buffer; pasted text is masked after the change; registers and undo history never receive the secret | Private undo/repeat state and macro limits |
| Validate known messages, ignore unknown types | Older frontends keep working with newer daemons                                                                                      | Unknown messages have no UI                |
| Frontend only; no D-Bus or helper             | Authentication state stays in one process                                                                                            | A daemon is required                       |

The per-request process follows the `git commit` editor pattern. The request
gets a dedicated process with the relevant context, the user's editor is not
blocked, and no authentication state survives between requests. The process can
set `shada=` and `history=0` so Ex commands typed on the response line are not
persisted.

Keeping the frontend in a plugin gives it a testable module boundary and its own
configuration. The daemon only needs a command to start; it does not carry
Neovim-specific Lua or key handling.

`vim.fn.inputsecret()` cannot express this model: it returns an empty string
both for an empty response and for cancellation, and it does not provide a
native buffer. The plugin uses a real one-line buffer instead. `:w` and `:wq`
submit, `:q` and `:q!` cancel, and an empty buffer is a valid response. `:wq` is
abbreviated to `:write` so the PAM result and the next prompt stay visible;
`:q` is abbreviated to `:q!` so an edited response does not trigger an
unsaved-changes prompt.

For a secret prompt the buffer shows one `*` per character and Lua memory holds
the real value. Typed characters are intercepted before insertion; text from
paste, registers, completion and Ex commands is captured from the buffer change
and masked. Undo and repeat are private to the plugin, macro recording is
disabled, and the buffer uses no swap file or undofile.

The real value does not persist in the buffer, Vim's undo history or a
register. It also does not reach a swap file, an undofile or the ShaDa file in
the daemon-spawned process. The password is base64-encoded only for the local
socket; that is encoding, not protection. The socket permissions and the
daemon's peer check are the protection.

The model covers password prompts only. Pasting a register captured from a
masked line inserts the visible stars; the hidden characters were never in the
register. Replaying an existing macro still works, but recording is disabled
during the prompt.

The plugin implements version 1 of the daemon protocol. `cancel_request` is
accepted for forward compatibility; the v1 daemon reports terminal states with
`done`. The polkit cookie never reaches the plugin.

## Boundaries

`lua/polkit/init.lua` is the public entry point. `config`, `protocol` and
`validate` are data and protocol modules. The `ui/` modules are primitives for
buffers, surfaces, input, rendering, secrets and transport; `ui/client.lua`
wires them together and owns process lifetime. `plugin/polkit.lua` provides
`:PolkitUI`.

The protocol state machine in `ui/session.lua` is independent of the socket and
buffer implementation. That keeps message handling testable without a real
daemon and keeps the controller focused on lifecycle.

## Direction

### Target shape

The plugin should remain a reference frontend for the daemon protocol: small,
replaceable and free of authentication state. A user who wants a different
prompt should be able to use another frontend without changing the daemon.

```
polkit-agentd ──▶ protocol
                     ├── per-request frontend
                     ├── persistent frontend
                     └── another frontend
```

### Roadmap

1. Current: per-request Neovim process, native one-line response, secret
   masking.
2. Persistent UI mode, reusing one Neovim process for multiple requests; this
   depends on a daemon protocol extension.
3. Identity changes after the first prompt, with the daemon owning the state
   machine.
4. Richer request metadata, including action descriptions.
5. Packaging and a documented plugin release path.

### Invariants

- The polkit cookie never reaches the plugin.
- The real secret stays in Lua memory. Typed characters do not enter the
  buffer; pasted or register text is masked and not retained. Registers, Vim's
  undo history and ShaDa do not receive the secret in the daemon-spawned
  process.
- The plugin does not implement polkit authorization, D-Bus registration or the
  helper conversation.
- The plugin does not start automatically; the daemon owns the per-request
  lifecycle.
- The frontend protocol is versioned.

### Open questions

- How a persistent UI should behave across requests, editor layout changes and
  daemon restarts.
- How identity changes should be presented without making the initial prompt
  ambiguous.
- Which action metadata belongs in the protocol and what the daemon should
  fetch.
- How much of the private secret history should survive a persistent UI.

## Limits

The current implementation handles one request at a time, fixes the identity
after selection, keeps the response to one line and does not fetch action
descriptions. Secret prompts use a private undo history, and macro recording is
disabled during them. The full list is in [SPEC.md](SPEC.md#limits).
