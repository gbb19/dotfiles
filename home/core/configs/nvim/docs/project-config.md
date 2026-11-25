# Project-local configuration trust

Project-local `.nvim.lua`, `.nvimrc`, and `.exrc` files are discovered from
Neovim's current directory upward, matching native `exrc` search order.
Already trusted files load early enough to configure the rest of startup.

Native `exrc` prompting is disabled because its View action replaces the
editing window with the project config. Unknown or changed files instead open
in a read-only floating review after the UI starts:

| Key | Action |
|---|---|
| `t` | Trust the exact reviewed contents and restart Neovim |
| `d` | Persistently deny the file |
| `<Esc>` or `q` | Decide later and ask again next startup |

Trust and deny decisions use Neovim's standard
`$XDG_STATE_HOME/nvim/trust` database. Trusting hashes the displayed buffer
rather than trusting only its path, avoiding the TOCTOU risk documented for
`:trust {file}`. Restarting after trust ensures the project config loads at the
same early startup boundary on its first accepted run.

Untrusted bytes are copied directly into an unlisted scratch buffer. The
preview does not use `:edit` or `bufload`, does not set a filetype, and disables
modelines and swap files, so reviewing it cannot trigger file-read/filetype
autocommands or execute project-provided settings. Immediately before trust,
the file is checked against the reviewed bytes again. Startup only executes
the captured contents when their SHA-256 hash already matches Neovim's trust
database.

If a trusted file changes, its hash no longer matches and the review appears
again. A denied file stays silent. Native management remains available:

```vim
:edit .nvim.lua
:trust
:trust ++deny
:trust ++remove
```

Use `:ProjectConfigReview` to rescan and review undecided or changed project
configuration without restarting first.

## Format on save

Format on save is available only in trusted workspaces. The current buffer and
global settings can be toggled with commands or their normal-mode mappings:

| Scope | Command | Keymap |
|---|---|---|
| Current buffer | `:FormatToggle` | `<leader>uf` |
| Global | `:FormatToggleGlobal` | `<leader>uF` |

Each toggle reports the selected setting and the effective state for the
current buffer. A global disable affects every buffer; a buffer disable only
affects that buffer. Workspace Safe Mode, quarantined files, and protected Git
editor buffers remain unformatted regardless of these toggles. Format-on-save
keeps its 2000 ms timeout and LSP fallback.

JavaScript, JSX, TypeScript, and TSX formatter selection uses the buffer's
actual filetype. `vim.g.project_formatters` overrides a specific filetype and
`vim.g.project_formatter` provides a global override; both are checked before
the default formatter, including for unnamed buffers. By default, Oxfmt is
selected only when an ancestor contains one of its supported configuration
files: `.oxfmtrc.json`, `.oxfmtrc.jsonc`, `oxfmt.config.ts`, or
`oxfmt.config.mts`. Oxlint configuration files do not select a formatter.

ESLint starts when an ESLint config is present. Flat config discovery supports
`eslint.config.js`, `.mjs`, `.cjs`, `.ts`, `.mts`, and `.cts`; legacy `.eslintrc`
files, including `.eslintrc.cjs`, are also recognized.

## TypeScript language server

In a JavaScript or TypeScript buffer, run `:TypeScriptLspSelect` to choose
`auto`, `tsc`, or `vtsls`. The choice applies to that workspace for the
current Neovim session. Use `auto` after changing the installed project SDK
to detect it again.

Automatic mode uses `vtsls` with the project's SDK when it finds TypeScript
below 7 and its `tsserver.js`. Otherwise it uses the native TypeScript 7+
server `tsc`. To set a preference for future sessions, add
`vim.g.project_typescript_lsp = "vtsls"` (or `"tsc"`) to the project's trusted
`.nvim.lua`. A selection made in the current session takes precedence.
