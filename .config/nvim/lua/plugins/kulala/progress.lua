-- Fidget progress lifecycle for Kulala requests.

local M = {}
local handles = {}
local registered = false

local function selected_environment()
  local environment = require("plugins.kulala.environment").get()
  return type(environment) == "string" and environment ~= "" and environment or nil
end

local function elapsed(duration)
  duration = tonumber(duration)
  if not duration or duration <= 0 then return nil end

  local milliseconds = duration / 1e6
  if milliseconds >= 1000 then return ("%.2fs"):format(milliseconds / 1000) end
  return ("%.0fms"):format(milliseconds)
end

local function finish_handle(record, message)
  if not record or record.done then return end
  record.done = true

  if record.handle then
    pcall(function() record.handle:report({ message = message }) end)
    pcall(function() record.handle:finish() end)
  end

  handles[record.context.id] = nil
end

local function latest_record()
  local latest
  for _, record in pairs(handles) do
    if not record.done and (not latest or record.context.started_at > latest.context.started_at) then
      latest = record
    end
  end
  return latest
end

---@param request DocumentRequest
function M.start(request)
  require("plugins.kulala.upstream").note_request_started()
  local ok, progress = pcall(require, "fidget.progress")

  local environment = selected_environment()
  local method = type(request) == "table" and tostring(request.method or "HTTP"):upper() or "HTTP"
  local name = type(request) == "table" and request.name or nil
  local message = name and name ~= "" and ("Sending %s · %s..."):format(method, name)
    or ("Sending %s request..."):format(method)

  local config = require("plugins.kulala.upstream").config()
  local timeout = config.kulala_core and tonumber(config.kulala_core.timeout) or nil
  local context = require("plugins.kulala.request_context").start(
    request,
    nil,
    math.max((timeout or 0) + 300000, 600000)
  )
  require("plugins.kulala.examples").bind(context, request)
  local record = {
    done = false,
    context = context,
  }
  if ok and progress.handle and type(progress.handle.create) == "function" then
    record.handle = progress.handle.create({
      title = environment and ("HTTP [%s]"):format(environment) or "HTTP",
      message = message,
      lsp_client = { name = "Kulala" },
    })
  end
  handles[context.id] = record

  if timeout and timeout > 0 then
    vim.defer_fn(function()
      if not record.done then finish_handle(record, "Timed out") end
    end, timeout + 250)
  end
  return record
end

---@param data? { response?: Response }
function M.complete(data)
  local response = type(data) == "table" and data.response or {}
  if require("plugins.kulala.upstream").consume_cancelled_response(response) then
    response._kulala_cancelled = true
    return
  end
  local context = require("plugins.kulala.request_context").attach(response)
  local record = context and handles[context.id] or nil
  if not record then return end

  local method = tostring(response.method or "HTTP"):upper()
  local status = tonumber(response.response_code) or tonumber(response.code)
  local timing = elapsed(response.duration)
  local parts = { method }
  if status and status > 0 then parts[#parts + 1] = tostring(status) end
  if timing then parts[#parts + 1] = timing end
  finish_handle(record, table.concat(parts, " · "))
end

---Finish the newest request when Kulala cancels its pending/running queue item.
---@return boolean cancelled
function M.cancel_latest()
  local record = latest_record()
  if not record then return false end
  -- Do not let a later request's response attach to this cancelled context.
  require("plugins.kulala.request_context").expire(record.context)
  finish_handle(record, "Cancelled")
  return true
end

---@param request DocumentRequest
---@return boolean continue
function M.before_request(request)
  -- A custom hook replaces Kulala's default flash, so preserve it explicitly.
  require("plugins.kulala.upstream").highlight_request(request)
  -- Progress UI must never prevent the request itself from running.
  pcall(M.start, request)
  return true
end

function M.setup()
  if registered then return end
  registered = true
  require("plugins.kulala.upstream").on_after_request(M.complete)
end

M._test = {
  handles = handles,
  cancel_latest = M.cancel_latest,
  timeout = function(record) finish_handle(record, "Timed out") end,
}

return M
