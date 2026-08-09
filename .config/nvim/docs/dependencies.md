# External dependencies

Neovim itself can open and edit files without every tool below. Each feature
should degrade independently when an optional executable is unavailable.

## Core plugin management

- Git: required by `vim.pack`, repository workflows, Diffview, and Gitsigns.
- `curl` and `tar`: required by the current nvim-treesitter installer and
  commonly used by Mason packages.

## Treesitter

The `main` rewrite of nvim-treesitter requires these tools when installing or
updating parsers:

- Neovim 0.12 or newer.
- `tree-sitter` CLI 0.26.1 or newer, installed by the system package manager.
- A C compiler.
- `curl` and `tar`.

Parser installation is not compiler-free. The portability check must verify
these tools instead of assuming that all plugins use prebuilt binaries.

## Orgmode

Orgmode builds its bundled Org Tree-sitter grammar on first use. A C compiler
and the standard build tools must therefore be available. Repair or reinstall
the grammar from Neovim with `:Org install_treesitter_grammar`.

Pandoc is optional and required only by the Org-to-Markdown clipboard export.

## Search and UI

- ripgrep (`rg`): Snacks grep and live-grep.
- fd: Snacks file discovery.
- A Nerd Font: configured icons.
- zsh: preferred by the Neovim workspace terminal when available; optional,
  with automatic fallback to Neovim's configured `shell`.
- tmux: optional terminal/window integration.
- `ps` and `pgrep`: optional process-inspection helpers used by the workspace
  tab close guard to distinguish an idle shell from an active child process.
  macOS/Linux provide these through the standard process tools; Windows is
  supported only when compatible `ps`/`pgrep` adapters are available (the
  executable-name check also strips `.exe`). If inspection is unavailable, the
  guard reports that state and keeps the non-bang close blocked; `:q!` remains
  the explicit override.
- OSC 52 support in the terminal: remote clipboard copy and, where supported,
  clipboard paste.
- Optional Snacks image tools: ImageMagick, Ghostscript, a LaTeX engine, and
  Mermaid CLI. Their absence must not fail core editing tests.

## Language tooling

- LSP servers and DAP adapters listed in `lua/languages/*.lua` are installed by
  Mason through `:PackLspInstall`.
- `codebook-lsp` is a code-aware spelling LSP installed as a pinned portable
  release binary by `setup/setup_devcontainer.sh`; it is intentionally kept
  outside Mason and must be available on `PATH`.
- Formatters are intentionally resolved from the project or system `PATH`;
  examples include `prettier`/`prettierd`, `stylua`, `gofumpt`, `rustfmt`,
  `ruff`, `black`, `oxfmt`, and `sql-formatter`.
- Mason itself may require `git`, `curl` or `wget`, `unzip`, `tar`, and `gzip`;
  individual packages may invoke ecosystems such as npm, cargo, or Python.

## Database workflows

- One database CLI matching the connection: `psql`, `mysql`, or `sqlite3`.
- Configured SQL execution calls those CLIs directly and keeps query/EXPLAIN
  history in process-local `nofile` buffers. The configured adapters therefore
  support PostgreSQL, MySQL/MariaDB, and SQLite connections.
- `postgres-language-server`: optional PostgreSQL LSP, installed as
  `postgres_lsp` through Mason.
  Neovim starts the per-buffer `lsp-proxy` client when a PostgreSQL connection
  succeeds and does not issue a global daemon stop at exit; shared daemon
  ownership remains with the process that started it.

Connection profile format, credential handling, process limits, and cancellation
are documented in `docs/database.md`.

## HTTP and GraphQL requests

Kulala requires:

- Neovim 0.12 or newer.
- `git` to download the `kulala-http` parser and queries.
- `curl` to download the `kulala-core` backend.
- `tree-sitter` CLI to generate the HTTP parser.
- A supported `kulala-core` architecture: x86_64 or arm64 on macOS/Linux, or
  x86_64 on Windows.

The backend is downloaded on first use unless `kulala_core.path` points to a
managed binary. Project setup, environment/private files, GraphQL schema
completion, and request keymaps are documented in `docs/kulala.md`.

Run `:checkhealth` in an interactive Neovim session after provisioning a new
machine. Headless health output can report expected UI, clipboard, tmux, or
optional image-tool warnings.
