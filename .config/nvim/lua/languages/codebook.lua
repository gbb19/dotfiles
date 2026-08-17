-- lua/languages/codebook.lua
-- Code-aware spelling diagnostics for source files and prose buffers.
-- The codebook-lsp executable is provisioned outside Mason by the devcontainer
-- setup script and must be available on PATH.

---@type LanguageConfig
return {
  lsp = {
    servers = { "codebook" },
  },
}
