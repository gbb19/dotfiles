# Orgmode

This configuration uses `nvim-orgmode/orgmode` for Org files, agenda views,
capture templates, and Org-aware completion.

## Notes workspace

The notes root is read from `ORG_DIRECTORY`; it defaults to `~/org`. The
default capture file is `inbox.org`, so create the directory before using the
Org mappings:

```sh
mkdir -p ~/org
touch ~/org/inbox.org
```

The path is canonicalized once at startup; a relative value is resolved from
Neovim's launch directory. Restart Neovim after changing `ORG_DIRECTORY`.

The directory is treated as an explicitly admitted personal-notes root. Once
admitted for the current Neovim process, Org buffers can stay in the current
project tab without launching an isolated Neovim process. Arbitrary external
paths remain protected by the normal workspace boundary.

Mappings:

- `<leader>oo` opens `inbox.org` in the dedicated Org tab, creating it only if
  needed. Its bufferline is scoped to the Org workspace, so it does not mix
  with project buffers. Closing that tab follows Neovim's normal tab selection
  and skips a Diffview/transient tab if native tab ordering would select one.
- `<leader>oa` opens the agenda in the current tab.
- Pressing `<Enter>` on an agenda item opens its source file in the dedicated
  Org tab, reusing that tab instead of adding a project bufferline entry.
- `<leader>oc` opens the capture prompt in the current tab.

The configured personal notes root is admitted automatically for the current
Neovim session when the active workspace is trusted. Safe Mode blocks these
actions; arbitrary external roots remain trust-gated.

Capture templates are available through the plugin's prompt:

- `j` — daily journal entry in `journal.org`, organized by day.
- `t` — TODO task in `inbox.org`.
- `n` — note in `inbox.org`.

Each capture template is kept in its own file under
`lua/plugins/orgmode/templates/`. The Daily template writes to
`journal.org` under `ORG_DIRECTORY` (or `~/org` by default).

Orgmode's own buffer mappings and `g?` help remain available inside Org
buffers. The bundled Org Tree-sitter grammar is installed by Orgmode on first
use. If parsing fails, run `:Org install_treesitter_grammar` and check
`:checkhealth orgmode`.

## Export to clipboard

Orgmode's export prompt includes `Copy Markdown to clipboard`. It uses Pandoc
to convert Org content to GitHub-Flavored Markdown and then writes the result
to Neovim's `+` clipboard register. Pandoc must be available in `$PATH`.

Mappings and commands:

- `<leader>oy` in an Org buffer — choose current heading, current subtree, or whole file, then copy immediately.
- Visual `<leader>oy` — export only the selected text and copy immediately.
- `:OrgCopyExport file|heading|subtree` — export and copy an explicit scope.
- `:'<,'>OrgCopyExport selection` — export and copy a linewise command range.

The existing `<leader>oe` export-to-file behavior is unchanged. Its export
prompt also contains `Copy Markdown to clipboard` for copying the whole file.
Unsaved buffer contents are used, and temporary files are removed after both
successful and failed exports.

The experimental Org LSP is intentionally disabled for now. Blink completion
uses Orgmode's native completion provider for tags, TODO keywords, properties,
planning keywords, and links.

Project headings use compact spacing by default (`org_blank_before_new_entry`
sets `heading = false`). Insert-mode Enter also follows Org list/heading
continuation behavior; `<leader><CR>` remains available for explicit
context-aware insertion.

Codebook spelling diagnostics are enabled for `org` buffers and use the
configured `ORG_DIRECTORY` as their LSP workspace root.
