local M = {}

function M.setup()
  -- Load Overseer explicitly so DAP integration does not depend on which
  -- plugin happened to be opened first in this Neovim process.
  local plugin_ok = pcall(require, "plugins.overseer")
  if not plugin_ok then return false end

  local ok, overseer = pcall(require, "overseer")
  if not ok then return false end

  overseer.enable_dap()
  return true
end

return M
