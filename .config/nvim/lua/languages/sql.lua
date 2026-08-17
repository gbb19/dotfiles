-- lua/languages/sql.lua
-- Language config for SQL.
-- Integrates with conform.nvim for formatting.

---@type LanguageConfig
return {
  lsp = {
    servers = {}, -- Completion comes from the custom database Blink sources.
    mason   = { "postgres_lsp" },
  },
  formatters = {
    sql = { "sql_formatter" }, -- Installed via npm project-locally or system-wide
  },
  treesitter = { "sql" },
}
