-- Compatibility boundary for Kulala public APIs and the few internal APIs this workflow needs.

local M = {}
local INSPECTION_BUFFER = "kulala://inspect"
local cancelled_errors = 0
local cancelled_responses = 0
local cancellation_serial = 0
local active_cancellation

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
  if ui and type(ui.interrupt_requests) == "function" then
    local ok, result = pcall(ui.interrupt_requests)
    if not ok then return false, tostring(result) end
    return result ~= false, nil
  end

  local bridge = module("kulala.cmd.kulala_core_bridge")
  if bridge and type(bridge.interrupt_active) == "function" then
    local ok, stopped = pcall(bridge.interrupt_active)
    if not ok then return false, tostring(stopped) end
    return stopped == true, nil
  end

  return false, nil
end

---Remember that the next malformed run result belongs to a cancelled request.
function M.note_cancelled_request()
  cancellation_serial = cancellation_serial + 1
  active_cancellation = cancellation_serial
  cancelled_errors = cancelled_errors + 1
  cancelled_responses = cancelled_responses + 1
  -- Do not let a missing completion callback suppress a later, unrelated
  -- Kulala error forever.
  vim.defer_fn(function()
    if cancelled_errors > 0 then cancelled_errors = cancelled_errors - 1 end
    if cancelled_responses > 0 then cancelled_responses = cancelled_responses - 1 end
    if active_cancellation == cancellation_serial then active_cancellation = nil end
  end, 5000)
  return cancellation_serial
end

---Invalidate delayed cleanup from an older cancellation when a new request starts.
function M.note_request_started()
  cancellation_serial = cancellation_serial + 1
  active_cancellation = nil
end

---@param token integer
---@return boolean
function M.cancellation_active(token)
  return active_cancellation == token
end

---Prevent Kulala from opening a synthetic cancelled response view.
function M.suppress_cancelled_ui()
  if not active_cancellation then return false end
  local db = module("kulala.db")
  if not db or type(db.global_update) ~= "function" then return false end
  local state = db.global_update()
  local responses = type(state) == "table" and state.responses or nil
  local position = type(state) == "table" and state.current_response_pos or nil
  local response = type(responses) == "table" and responses[position or #responses] or nil
  if type(response) ~= "table" or tonumber(response.code) ~= 1 then return false end
  return tostring(response.errors or ""):find("invalid kulala-core run output", 1, true) ~= nil
    or tostring(response.body or "") == "No response body (check Verbose output)"
end

---Kulala currently reports a killed kulala-core process as an invalid result.
---Suppress only that one error after an explicit user cancellation.
function M.consume_cancelled_error(message)
  if cancelled_errors > 0 and tostring(message):find("invalid kulala-core run output", 1, true) then
    cancelled_errors = cancelled_errors - 1
    return true
  end
  return false
end

---Ignore the late response event produced by a killed kulala-core process.
function M.consume_cancelled_response(response)
  local errors = type(response) == "table" and tostring(response.errors or "") or ""
  local empty_failure = type(response) == "table"
    and tonumber(response.code) == 1
    and tostring(response.body or "") == "No response body (check Verbose output)"
  if cancelled_responses > 0
    and (errors:find("invalid kulala-core run output", 1, true) or empty_failure)
  then
    cancelled_responses = cancelled_responses - 1
    return true
  end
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
