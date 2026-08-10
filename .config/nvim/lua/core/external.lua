-- Small, explicit boundary for opening a path or URL outside Neovim.

local M = {}

local function open_command(target)
  if vim.fn.has("mac") == 1 and vim.fn.executable("open") == 1 then
    return { "open", target }
  end
  if vim.fn.has("win32") == 1 and vim.fn.executable("rundll32") == 1 then
    return { "rundll32", "url.dll,FileProtocolHandler", target }
  end

  -- Keep the order compatible with Neovim's Unix/WSL handlers.
  for _, executable in ipairs({ "wslview", "explorer.exe", "xdg-open", "lemonade" }) do
    if vim.fn.executable(executable) == 1 then return { executable, target } end
  end

  return nil, "no external opener found (install xdg-open, wslview, or lemonade)"
end

---@param target string
---@return boolean
---@return string|nil
function M.open(target)
  if type(target) ~= "string" or target == "" then return false, "empty path or URL" end

  local command, command_error = open_command(target)
  if not command then return false, command_error end

  local ok, job = pcall(vim.fn.jobstart, command, { detach = true })
  if not ok or type(job) ~= "number" or job <= 0 then
    return false, "failed to start external opener"
  end
  return true, nil
end

M._command = open_command

return M
