-- lua/languages/python.lua
-- Language config for Python.
-- LSP server overrides live in lua/plugins/lsp/servers/basedpyright.lua

---@type LanguageConfig
return {
  lsp = {
    servers = { "basedpyright", "ruff" },
    mason = { "basedpyright", "ruff" }, -- basedpyright and ruff will be installed via Mason
  },
  formatters = {
    -- Formatting only; organize imports explicitly through a Ruff code action.
    python = { "ruff_format", "black", stop_after_first = true },
  },
  treesitter = { "python" },
}
