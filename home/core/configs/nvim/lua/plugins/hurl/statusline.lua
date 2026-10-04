-- lua/plugins/hurl/statusline.lua
-- Lualine component for Hurl environment indicator and result status.

local M = {}

local function current_buffer()
  local bufnr = vim.api.nvim_get_current_buf()
  return vim.api.nvim_buf_is_valid(bufnr) and bufnr or 0
end

---@param bufnr? integer
---@return string|nil
function M.environment(bufnr)
  bufnr = bufnr or current_buffer()
  if not bufnr or bufnr == 0 then return nil end
  local ft = vim.bo[bufnr].filetype
  if ft ~= "hurl" and ft ~= "hurl_result" then return nil end
  local ok, env = pcall(require, "plugins.hurl.environment")
  if not ok then return nil end
  return env.get(bufnr)
end

---@return string
function M.status()
  local bufnr = current_buffer()
  local ft = vim.bo[bufnr].filetype
  if ft ~= "hurl" and ft ~= "hurl_result" then return "" end

  local env = M.environment(bufnr)
  if env and env ~= "" then
    return "HURL " .. env
  end

  if ft == "hurl_result" then
    return "HURL RESULT"
  end

  return "HURL"
end

---@return string
function M.color()
  local env = M.environment() or ""
  if env:lower():find("prod", 1, true) then
    return "DiagnosticError"
  end
  return "DiagnosticInfo"
end

return M
