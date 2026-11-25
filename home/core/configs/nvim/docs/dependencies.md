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

## Search and UI

- Themes: OneDark, TokyoNight and Catppuccin are managed by the native package
  registry. No separate theme manager is needed; see [themes.md](themes.md).
  Catppuccin builds its normal compiled cache under Neovim's cache directory.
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
- OSC 52 write support in the terminal: remote clipboard copy. Clipboard paste
  uses the terminal's normal paste action by default; OSC 52 read support can
  be enabled with `NVIM_OSC52_PASTE=1` when the terminal is configured for it.
- Optional Snacks image tools: ImageMagick, Ghostscript, a LaTeX engine, and
  Mermaid CLI. Their absence must not fail core editing tests.

## Language tooling

- LSP servers and DAP adapters listed in `lua/languages/*.lua` are installed by
  Mason through `:PackLspInstall`.
- JavaScript and TypeScript select `vtsls` for an installed project SDK older
  than TypeScript 7. TypeScript 7+ uses `tsc --lsp --stdio`, checking a
  compatible project compiler before `PATH`. Without a project SDK, `tsc`
  can use the compiler on `PATH`. Mason offers both packages through
  `:PackLspInstall typescript`.
- Inherited tools precede Mason on PATH. Python projects can supply Python,
  Basedpyright, Ruff, pytest, and `debugpy-adapter` via Nix/direnv; the optional
  venv selector changes the application interpreter for LSP, DAP, and Python
  Overseer tasks. See [python.md](python.md). Debugpy is externally provisioned.
- `codebook-lsp` is a code-aware spelling LSP installed as a pinned portable
  release binary by `setup/setup_devcontainer.sh`; it is intentionally kept
  outside Mason and must be available on `PATH`.
- Formatters are intentionally resolved from the project or system `PATH`;
  examples include `prettier`/`prettierd`, `stylua`, `gofumpt`, `rustfmt`,
  `ruff`, `black`, `oxfmt`, and `sql-formatter`.
- LuaLS (`lua_ls`) is installed through Mason. On Neovim 0.12, the Neovim
  runtime supplies the Neovim API types; `lazydev.nvim` dynamically updates
  plugin/workspace libraries, so a `.luarc.json` or manual
  `Lua.diagnostics.globals = { "vim" }` workaround is not needed.
- StyLua 2.x is the recommended Lua formatter. Run this read-only repository
  check with: `stylua --check init.lua lua ftplugin tests`.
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
