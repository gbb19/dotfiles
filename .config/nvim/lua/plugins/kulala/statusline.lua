-- Lazy-safe Kulala environment component for lualine.

local M = {}
local supported_filetypes = {
  http = true,
  rest = true,
}

---@return string|nil environment
function M.environment()
  if not supported_filetypes[vim.bo.filetype] then return nil end

  -- lualine starts before the optional Kulala package is activated. Requiring
  -- it only for HTTP buffers preserves that loading boundary.
  local ok, kulala = pcall(require, "kulala")
  if not ok or type(kulala.get_selected_env) ~= "function" then return nil end

  local environment = kulala.get_selected_env()
  if type(environment) ~= "string" or environment == "" then return nil end
  return environment
end

---@return string
function M.status()
  local environment = M.environment()
  return environment and ("ENV " .. environment) or ""
end

---@return string highlight_group
function M.color()
  local environment = M.environment()
  if environment and environment:lower():find("prod", 1, true) then return "DiagnosticError" end
  return "DiagnosticInfo"
end

return M
