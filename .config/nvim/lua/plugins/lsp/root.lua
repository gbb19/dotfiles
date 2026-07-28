local M = {}

---@param bufnr integer
---@return boolean
function M.is_virtual(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  return name:match("^%a[%w+.-]*://") ~= nil
end

---@param config vim.lsp.Config
---@return fun(bufnr: integer, on_dir: fun(root_dir?: string))
function M.guard(config)
  local root_dir = config.root_dir
  local root_markers = config.root_markers

  return function(bufnr, on_dir)
    if not require("core.workspace_security").is_buffer_allowed(bufnr) then return end
    -- Diffview index buffers can be writable with buftype="", so Neovim's
    -- built-in buftype check alone cannot distinguish them from real files.
    if M.is_virtual(bufnr) then return end

    if type(root_dir) == "function" then
      root_dir(bufnr, on_dir)
    elseif type(root_dir) == "string" then
      on_dir(root_dir)
    elseif root_markers then
      on_dir(vim.fs.root(bufnr, root_markers))
    else
      on_dir(nil)
    end
  end
end

return M
