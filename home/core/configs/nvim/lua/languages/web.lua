-- lua/languages/web.lua
-- Language config for shared web tooling (CSS, SCSS, and HTML).

---@type LanguageConfig
return {
  lsp = {
    -- Keep the installed Mason package/server id until the canonical
    -- emmet_language_server package is migrated explicitly.
    servers = { "emmet_ls" },
    mason = { "emmet_ls" },
  },
  formatters = {
    css = { "prettierd", "prettier", stop_after_first = true },
    scss = { "prettierd", "prettier", stop_after_first = true },
    html = { "prettierd", "prettier", stop_after_first = true },
  },
  treesitter = { "css", "scss", "html" },
}
