-- lua/languages/http.lua
-- Language config for HTTP / REST client buffers.

---@type LanguageConfig
return {
  treesitter = { "http" },
  formatters = {
    http = { "http_formatter" },
  },
}
