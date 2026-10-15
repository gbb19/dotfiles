local M = {}
local labels = {}

local function current_root()
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= "python" or vim.bo[bufnr].buftype ~= "" then return nil end
  local security = require("core.workspace_security")
  if not security.is_buffer_allowed(bufnr) then return nil end
  return security.current_root()
end

---Render cached text only; resolving preferences and executable paths belongs
---to editor events, not the statusline redraw loop.
---@return string
function M.status()
  local root = current_root()
  return root and labels[root] or ""
end

---@return string highlight_group
function M.color() return M.status() == "Python: unavailable" and "DiagnosticWarn" or "DiagnosticInfo" end

function M.refresh()
  local root = current_root()
  if not root then return end
  local environment = require("plugins.python.environment").resolve(root, { quiet = true })
  local label = "Python: unavailable"
  if environment then
    -- Environment names are literal statusline text, including any '%' chars.
    local name = environment.venv and vim.fs.basename(environment.venv) or "PATH"
    label = "Python: " .. name:gsub("%%", "%%%%"):gsub("[%c]", " ")
  end
  labels[root] = label
  require("lualine").refresh({ place = { "statusline" } })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("PythonEnvironmentStatusline", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TabEnter", "FileType", "FocusGained" }, {
    group = group,
    callback = M.refresh,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "PythonEnvChanged", "WorkspaceTabChanged" },
    callback = M.refresh,
  })
  M.refresh()
end

return M
