# Upstream compatibility notes

Check these primary sources before changing package, LSP, completion, session,
or Treesitter behavior:

- Neovim package manager: <https://neovim.io/doc/user/pack/>
- Neovim LSP: <https://neovim.io/doc/user/lsp/>
- Neovim providers: <https://neovim.io/doc/user/provider.html>
- nvim-lspconfig migration: <https://github.com/neovim/nvim-lspconfig>
- mason.nvim: <https://github.com/mason-org/mason.nvim>
- mason-lspconfig.nvim: <https://github.com/mason-org/mason-lspconfig.nvim>
- nvim-treesitter main rewrite:
  <https://github.com/nvim-treesitter/nvim-treesitter>
- blink.cmp: <https://cmp.saghen.dev/>
- Snacks picker: <https://github.com/folke/snacks.nvim/blob/main/docs/picker.md>
- Theme integration contracts: native `ColorSchemePre`/`ColorScheme`, lualine's
  theme function and native ColorScheme refresh, Bufferline's highlight references,
  and Snacks picker `on_change`, `on_close`, `confirm` callbacks. See
  [themes.md](themes.md); do not reuse Snacks' built-in colorscheme preview state.
- Kulala HTTP/GraphQL client: <https://github.com/mistweaverco/kulala.nvim>

Repository policy:

- Use `vim.pack` and commit `nvim-pack-lock.json` with plugin changes.
- On Home Manager, Neovim's config links to the writable checkout via
  `config.lib.file.mkOutOfStoreSymlink`. Native `vim.pack` writes its lockfile
  in `stdpath("config")`, so copying this config into the read-only Nix store
  prevents package installation and updates. Keep the checkout at
  `~/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim` on Nix hosts.
- `:PackUpdate` (also `:PackageUpdate`) downloads updates and opens a report;
  `:write` confirms and `:quit` discards. `:PackUpdateForce` (also
  `:PackageUpdateForce`) applies updates without the report. Restart Neovim
  after updating, review the checkout's lockfile diff, and commit it.
- Keep all plugin names, sources, version ranges, and ownership in
  `lua/core/packages.lua`. Entrypoint modules call its group-specific `add()`
  at their existing loading trigger; `PackClean` consumes its deterministic
  declared-name inventory instead of scanning Lua source text.
- Use `vim.lsp.config()` and `vim.lsp.enable()`; do not use the deprecated
  `require("lspconfig").SERVER.setup()` framework.
- mason-lspconfig values are lspconfig server names such as `rust_analyzer`,
  not Mason package names such as `rust-analyzer`.
- Keep formatters project-local or on the system `PATH`; this is a repository
  reproducibility policy, not a limitation of Mason.
- `lua/languages/web.lua` owns shared CSS/SCSS/HTML formatters and parsers;
  TypeScript owns only JavaScript/TypeScript tooling, while JSON and Markdown
  own their own formatters. Tailwind remains opt-in LSP-only and does not own
  the CSS parser.
- Web Emmet intentionally keeps the installed `emmet_ls`/`emmet-ls` server id;
  migrating to `emmet_language_server` requires an explicit Mason install.
- Editor-required parsers such as `regex` are explicit registry requirements:
  they are included in the no-argument `PackLspInstall` aggregate but not in a
  targeted language install.
- nvim-treesitter must load at startup because its current main branch does not
  support lazy loading.
- blink.cmp tracks the version 1 range so supported systems can use release
  binaries without a Rust toolchain.
- Kulala tracks the version 6 range. Read `:help kulala.NEWS` and validate
  environment, GraphQL schema, and scripting syntax against the locked
  revision before changing workflows.
- The per-source result adapter subscribes through public `kulala.api`
  `after_request`, but uses `kulala.ui.markdown` for response formatting and
  `kulala.ui.close_kulala_buffer` to replace the transient upstream UI without
  deleting the HTTP source buffer. Treat those internal UI modules as
  revision-sensitive contracts covered by `tests/kulala_results.lua`.
