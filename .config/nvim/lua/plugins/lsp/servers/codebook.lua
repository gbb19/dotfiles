-- lua/plugins/lsp/servers/codebook.lua
-- Codebook is intentionally restricted to real, editable source buffers.

local filetypes = {
  "c",
  "css",
  "gitcommit",
  "go",
  "haskell",
  "html",
  "java",
  "javascript",
  "javascriptreact",
  "lua",
  "markdown",
  "php",
  "python",
  "ruby",
  "rust",
  "swift",
  "toml",
  "text",
  "typescript",
  "typescriptreact",
  "zig",
}

local function root_dir(bufnr, on_dir)
  -- Kulala/database result panes and plugin scratch buffers are not source
  -- documents, even when a plugin gives one of them a prose-like filetype.
  if vim.bo[bufnr].buftype ~= "" then return end
  if vim.api.nvim_buf_get_name(bufnr) == "" then return end

  local root = vim.fs.root(bufnr, { ".git", "codebook.toml", ".codebook.toml" })
  if root then on_dir(root) end
end

---@type vim.lsp.Config
return {
  cmd = { "codebook-lsp", "serve" },
  filetypes = filetypes,
  root_markers = { ".git", "codebook.toml", ".codebook.toml" },
  root_dir = root_dir,
}
