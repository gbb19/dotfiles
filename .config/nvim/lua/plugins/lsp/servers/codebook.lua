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
  "org",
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

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function org_root()
  local configured = vim.env.ORG_DIRECTORY
  local root = configured and configured ~= "" and configured or "~/org"
  return normalize(root)
end

local function is_within(path, root)
  local relative = vim.fs.relpath(root, path)
  return relative ~= nil
    and relative ~= ".."
    and not relative:match("^%.%.[/\\]")
end

local function root_dir(bufnr, on_dir)
  -- Kulala/database result panes and plugin scratch buffers are not source
  -- documents, even when a plugin gives one of them a prose-like filetype.
  if vim.bo[bufnr].buftype ~= "" then return end
  if vim.api.nvim_buf_get_name(bufnr) == "" then return end

  local path = normalize(vim.api.nvim_buf_get_name(bufnr))
  if vim.bo[bufnr].filetype == "org" then
    local root = org_root()
    if is_within(path, root) then
      on_dir(root)
      return
    end
  end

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
