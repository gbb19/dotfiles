local M = {}

---Use native realpaths for workspace identity, including paths from vim.fs.dirname.
---@param path string
---@return string
function M.canonical(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"), { expand_env = false })
  return vim.uv.fs_realpath(absolute) or absolute
end

---vim.fs.joinpath collapses the leading double slash of a UNC share.
---@param base string
---@param ... string
---@return string
function M.join(base, ...)
  local path = vim.fs.joinpath(base, ...)
  if base:match("^[/\\][/\\]") and path:match("^/[^/]") then return "/" .. path end
  return path
end

---Stop ancestor searches at the share, just as at a drive root.
---@param path string
---@return string?
function M.parent(path)
  if path:match("^[/\\][/\\]") then
    local unc = path:gsub("\\", "/"):gsub("^//%?/[Uu][Nn][Cc]/", "//")
    if unc:match("^//[^/]+/[^/]+/?$") then return nil end
  end
  local parent = vim.fs.dirname(path)
  if parent ~= path then return parent end
end

return M
