# Theme-aware UI

Use `<leader>ft` or `:Theme` to open the theme picker. Moving through its list
previews the theme across the editor. Enter confirms and saves; Escape/closing
the picker restores the original colorscheme and background. The preview pane
contains a small Lua sample. Fast navigation and delayed close callbacks cannot
apply an obsolete preview.

`:Theme catppuccin-latte` applies and saves directly, with name completion.
Native `:colorscheme habamax` refreshes the same shared UI but changes only this
session; it does not replace the saved preference.

## Included providers

- `onedark`: the existing customized OneDark palette and syntax.
- `tokyonight-night`, `tokyonight-storm`, `tokyonight-moon`, `tokyonight-day`.
- `catppuccin-latte`, `catppuccin-frappe`, `catppuccin-macchiato`, `catppuccin-mocha`.

The picker also discovers other colorschemes on Neovim's runtimepath. Generic
themes retain their native syntax and derive shared UI colors from resolved
native highlights. This is best-effort adaptation, not a hand-tuned guarantee
for every external theme. Managed aliases `tokyonight` and `catppuccin` select
Moon and Mocha; the picker lists the explicit variants without alias duplicates.
Day and Latte select a light background; the other included variants select dark.

Borders, picker/input surfaces, dashboard paths, indentation, Blink floats,
Bufferline/workspace tabs, lualine/winbar, search, diagnostic underlines and
Treesitter context use the current semantic palette. Existing layouts and border
shapes stay unchanged. Picker/input surfaces match the editor; completion and
documentation floats use the panel color, preserving OneDark's existing design.
New adapters enforce readable selection and search foreground contrast while
OneDark retains its original colors exactly.

## Persistence and recovery

Confirmed choices are stored as a small versioned JSON record at
`stdpath("state")/theme/selection.json`, for example:

```json
{"version":1,"colorscheme":"catppuccin-latte","background":"light"}
```

The selection is global across projects. Each running Neovim keeps its current
theme; the last explicit saved selection wins for future processes. Writes use
a private temporary file and atomic replacement. Preview, cancellation, native
`:colorscheme` and exit never save. A failed colorscheme load restores the
previous theme; a save failure warns and leaves the old preference intact (the
picker stays open, so cancel still restores its original theme).

The 2026 provider reports internal names `code-2026-dark` and `code-2026-light`.
Selections use the loadable names `dark-2026` and `light-2026`; existing saved
internal names are accepted when restoring a theme.

Missing preferences use OneDark. Invalid records or unavailable saved schemes
warn and fall back to OneDark, then Neovim's `default` if OneDark cannot load.
Fallback does not overwrite the preference. Installation failures from the
native package manager still require resolving the package problem.

## Architecture and extension

- `lua/plugins/theme.lua`: registry loading and startup only.
- `lua/core/theme/init.lua`: selection, native events, refresh, commands and
  preview transaction lifecycle.
- `lua/core/theme/palette.lua`: semantic fields, resolved native colors,
  blending and contrast helpers. The generic adapter reads only groups the
  shared overlay does not own, preventing feedback from the previous theme.
- `lua/core/theme/providers.lua`: native provider setup, variants and adapters.
- `lua/core/theme/onedark.lua`: the preserved customized OneDark palette.
- `lua/core/theme/highlights.lua`: shared UI highlight definitions.
- `lua/core/theme/picker.lua`: supported Snacks picker callbacks and sample.
- `lua/core/theme/state.lua`: validated, atomic preference storage.

Use `require("core.theme").palette()` to read a copy of the active palette.
UI modules should use shared highlight references or fetch this palette when
rebuilding, not cache OneDark hex values. lualine uses a dynamic theme function;
Bufferline keeps its native ColorScheme handler and resolves `UiBorder`/`TabLine`.
The engine publishes colors immediately during ColorScheme, then performs a
generation-guarded final highlight pass after native plugin handlers. It does
not recursively emit ColorScheme or eagerly load UI consumers.

To add a theme, declare it in the `theme` group in `core.packages`, install it
with native `vim.pack`, and commit its lock entry. An adapter is optional: the
generic palette works first. For a tuned provider, add variant names, background
policy, one-time native setup and a semantic palette in `providers.lua`. Preserve
native syntax; place shared UI changes in `highlights.lua`, not provider hooks.
Repository-name aliases (Catppuccin's repository is named `nvim`) must retain an
explicit native spec `name` so installation, lockfile and PackClean agree.

There is no automatic OS appearance sync, transparency toggle, project-specific
theme, or background theme update watcher in this implementation.

## Verification

`tests/theme.lua` runs in both test runners with an isolated preference path.
It covers all included variants, generic roundtrips, native switching, lazy
consumers, real Snacks picker callbacks, preview races, confirmation/cancellation,
atomic-state failures and restart recovery. Run `./tests/run.sh` for the full
suite. For visual checks, keep completion/docs, an input or picker, splits and
workspace tabs visible while switching between OneDark, TokyoNight and Latte.
