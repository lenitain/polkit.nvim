# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-10

### Added

- A Neovim 0.13+ frontend for `polkit-agentd` using UI protocol version 1
  over the daemon's Unix socket.
- A read-only request buffer and a one-line response buffer with normal
  Neovim editing. `:w` or `:wq` submits, `:q` or `:q!` cancels, and an empty
  response is distinct from cancelling.
- Secret prompts mask input as one `*` per character; the real value stays
  outside the buffer, undo history, registers, swap files and ShaDa.
- Optional `setup()` switches for displayed fields and `on_request`,
  `on_prompt` and `on_done` hooks.
- `:PolkitUI` for running the prompt in the current editor and
  `:checkhealth polkit` for diagnostics.

[Unreleased]: https://github.com/lenitain/polkit.nvim/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/lenitain/polkit.nvim/releases/tag/v0.1.0
