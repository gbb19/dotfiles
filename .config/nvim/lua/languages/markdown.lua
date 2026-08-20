-- lua/languages/markdown.lua
-- Language config for Markdown syntax highlighting.

---@type LanguageConfig
return {
  formatters = {
    markdown = { "prettierd", "prettier", stop_after_first = true },
  },
  treesitter = { "markdown", "markdown_inline" },
}
