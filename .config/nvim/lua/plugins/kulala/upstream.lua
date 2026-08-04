-- Compatibility boundary for Kulala public APIs and the few internal APIs this workflow needs.

local M = {}
local INSPECTION_BUFFER = "kulala://inspect"

local function module(name)
  local ok, value = pcall(require, name)
  return ok and value or nil
end

function M.config()
  local config = module("kulala.config")
  if not config or type(config.get) ~= "function" then return {} end
  local ok, value = pcall(config.get)
  return ok and type(value) == "table" and value or {}
end

function M.on_after_request(callback)
  local api = module("kulala.api")
  if not api or type(api.on) ~= "function" then return false end
  return pcall(api.on, "after_request", callback)
end

function M.highlight_request(request)
  local utils = module("kulala.ui.utils")
  if utils and type(utils.highlight_request) == "function" then return pcall(utils.highlight_request, request) end
  return false
end

function M.close_response_ui()
  local ui = module("kulala.ui")
  if ui and type(ui.close_kulala_buffer) == "function" then return pcall(ui.close_kulala_buffer) end
  return false
end

---Interrupt the active Kulala request (and queued requests, newest first).
function M.interrupt_requests()
  local ui = module("kulala.ui")
  if ui and type(ui.interrupt_requests) == "function" then return pcall(ui.interrupt_requests) end
  return false
end

function M.inspection_buffer()
  local bufnr = vim.fn.bufnr(INSPECTION_BUFFER)
  return bufnr >= 0 and vim.api.nvim_buf_is_valid(bufnr) and bufnr or nil
end

function M.close_inspection(expected_buf)
  local bufnr = M.inspection_buffer()
  if not bufnr or (expected_buf and expected_buf ~= bufnr) then return false end
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
  end
  if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_delete, bufnr, { force = true }) end
  return true
end

function M.inspect_request_lines(bufnr)
  local bridge = module("kulala.cmd.kulala_core_bridge")
  if not bridge or type(bridge.inspect_request_at_cursor) ~= "function" then
    return nil, "Kulala inspect API unavailable"
  end
  local ok, lines, error = pcall(bridge.inspect_request_at_cursor, bufnr)
  if not ok then return nil, tostring(lines) end
  return lines, error
end

function M.refresh_environment_catalog(bufnr, force, callback)
  local manager = module("kulala.ui.env_manager")
  if not manager or type(manager.refresh_async) ~= "function" then
    callback(nil, "Kulala environment catalog API unavailable")
    return false
  end
  local ok, error = pcall(vim.api.nvim_buf_call, bufnr, function()
    manager.refresh_async(force == true, callback)
  end)
  if not ok then callback(nil, tostring(error)) end
  return ok
end

function M.invalidate_environment_catalog()
  local manager = module("kulala.ui.env_manager")
  if not manager or type(manager.invalidate_cache) ~= "function" then return false end
  return pcall(manager.invalidate_cache)
end

function M.selected_environment()
  local kulala = module("kulala")
  if not kulala or type(kulala.get_selected_env) ~= "function" then return nil end
  local ok, environment = pcall(kulala.get_selected_env)
  return ok and environment or nil
end

function M.select_environment(environment)
  local kulala = module("kulala")
  if not kulala or type(kulala.set_selected_env) ~= "function" then return false end
  return pcall(kulala.set_selected_env, environment)
end

function M.clear_environment()
  vim.g.kulala_selected_env = nil
  local db = module("kulala.db")
  if db and type(db.update) == "function" then
    pcall(function() db.update().selected_env = nil end)
  end
end

function M.markdown()
  return module("kulala.ui.markdown")
end

return M
