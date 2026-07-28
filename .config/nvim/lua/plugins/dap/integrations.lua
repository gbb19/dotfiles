local M = {}

function M.setup()
  local ok, overseer = pcall(require, "overseer")
  if ok then overseer.enable_dap() end
end

return M
