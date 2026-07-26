-- Fidget progress lifecycle for Kulala requests.

local M = {}
local active
local registered = false
local generation = 0

local function selected_environment()
  local ok, kulala = pcall(require, "kulala")
  if not ok or type(kulala.get_selected_env) ~= "function" then return nil end
  local environment = kulala.get_selected_env()
  return type(environment) == "string" and environment ~= "" and environment or nil
end

local function elapsed(duration)
  duration = tonumber(duration)
  if not duration or duration <= 0 then return nil end

  local milliseconds = duration / 1e6
  if milliseconds >= 1000 then return ("%.2fs"):format(milliseconds / 1000) end
  return ("%.0fms"):format(milliseconds)
end

local function finish(record, message)
  if not record or record.done then return end
  record.done = true

  pcall(function() record.handle:report({ message = message }) end)
  pcall(function() record.handle:finish() end)

  if active == record then active = nil end
end

---@param request DocumentRequest
function M.start(request)
  if active then finish(active, "Stopped") end

  local ok, progress = pcall(require, "fidget.progress")
  if not ok or not progress.handle or type(progress.handle.create) ~= "function" then return end

  generation = generation + 1
  local environment = selected_environment()
  local method = type(request) == "table" and tostring(request.method or "HTTP"):upper() or "HTTP"
  local name = type(request) == "table" and request.name or nil
  local message = name and name ~= "" and ("Sending %s · %s..."):format(method, name)
    or ("Sending %s request..."):format(method)

  local record = {
    generation = generation,
    done = false,
    handle = progress.handle.create({
      title = environment and ("HTTP [%s]"):format(environment) or "HTTP",
      message = message,
      lsp_client = { name = "Kulala" },
    }),
  }
  active = record

  local config_ok, config = pcall(function() return require("kulala.config").get() end)
  local timeout = config_ok and config.kulala_core and tonumber(config.kulala_core.timeout) or nil
  if timeout and timeout > 0 then
    vim.defer_fn(function()
      if active == record and active.generation == record.generation then finish(record, "Timed out") end
    end, timeout + 250)
  end
end

---@param data? { response?: Response }
function M.complete(data)
  local record = active
  if not record then return end

  local response = type(data) == "table" and data.response or {}
  local method = tostring(response.method or "HTTP"):upper()
  local status = tonumber(response.response_code) or tonumber(response.code)
  local timing = elapsed(response.duration)
  local parts = { method }
  if status and status > 0 then parts[#parts + 1] = tostring(status) end
  if timing then parts[#parts + 1] = timing end
  finish(record, table.concat(parts, " · "))
end

---@param request DocumentRequest
---@return boolean continue
function M.before_request(request)
  -- A custom hook replaces Kulala's default flash, so preserve it explicitly.
  pcall(function() require("kulala.ui.utils").highlight_request(request) end)
  -- Progress UI must never prevent the request itself from running.
  pcall(M.start, request)
  return true
end

function M.setup()
  if registered then return end
  registered = true
  require("kulala.api").on("after_request", M.complete)
end

return M
