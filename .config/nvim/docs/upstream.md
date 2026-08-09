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
- Kulala HTTP/GraphQL client: <https://github.com/mistweaverco/kulala.nvim>
- Orgmode: <https://github.com/nvim-orgmode/orgmode>

Repository policy:

- Use `vim.pack` and commit `nvim-pack-lock.json` with plugin changes.
- Use `vim.lsp.config()` and `vim.lsp.enable()`; do not use the deprecated
  `require("lspconfig").SERVER.setup()` framework.
- mason-lspconfig values are lspconfig server names such as `rust_analyzer`,
  not Mason package names such as `rust-analyzer`.
- Keep formatters project-local or on the system `PATH`; this is a repository
  reproducibility policy, not a limitation of Mason.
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
- Orgmode compatibility shims wrap its public capture, tag, and agenda actions
  at the locked revision. Keep them narrow and validate changes with
  `tests/orgmode_config.lua`; clipboard export intentionally uses Neovim's
  process and Tree-sitter APIs instead of Orgmode's private helpers.
