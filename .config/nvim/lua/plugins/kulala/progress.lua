-- Fidget progress lifecycle for Kulala requests.

local M = {}
local active = {}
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

  if record.handle then
    pcall(function() record.handle:report({ message = message }) end)
    pcall(function() record.handle:finish() end)
  end

  for index, candidate in ipairs(active) do
    if candidate == record then
      table.remove(active, index)
      break
    end
  end
end

local function normalize_path(path)
  if type(path) ~= "string" or path == "" then return "" end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function request_identity(request)
  request = type(request) == "table" and request or {}
  local source_buf = vim.api.nvim_get_current_buf()
  local source_path = normalize_path(vim.api.nvim_buf_get_name(source_buf))
  local path = normalize_path(request.file)
  if path == "" then path = source_path end
  return {
    path = path,
    source_buf = source_buf,
    source_path = source_path,
    line = tonumber(request.show_icon_line_number) or tonumber(request.start_line) or 0,
    method = tostring(request.method or ""):upper(),
    name = tostring(request.name or ""),
  }
end

local function matching_record(response)
  response = type(response) == "table" and response or {}
  local path = normalize_path(response.file)
  if path == "" then path = normalize_path(response.buf_name) end
  local line = tonumber(response.line) or 0
  local method = tostring(response.method or ""):upper()
  local name = tostring(response.name or "")

  local fallback
  for _, record in ipairs(active) do
    if not record.done then
      fallback = fallback or record
      local identity = record.identity
      local same_path = path == "" or identity.path == "" or identity.path == path
      local same_line = line == 0 or identity.line == 0 or identity.line == line
      local same_method = method == "" or identity.method == "" or identity.method == method
      local same_name = name == "" or identity.name == "" or identity.name == name
      if same_path and same_line and same_method and same_name then return record end
    end
  end
  return fallback
end

---@param request DocumentRequest
function M.start(request)
  local ok, progress = pcall(require, "fidget.progress")

  generation = generation + 1
  local environment = selected_environment()
  local method = type(request) == "table" and tostring(request.method or "HTTP"):upper() or "HTTP"
  local name = type(request) == "table" and request.name or nil
  local message = name and name ~= "" and ("Sending %s · %s..."):format(method, name)
    or ("Sending %s request..."):format(method)

  local record = {
    generation = generation,
    done = false,
    identity = request_identity(request),
  }
  if ok and progress.handle and type(progress.handle.create) == "function" then
    record.handle = progress.handle.create({
      title = environment and ("HTTP [%s]"):format(environment) or "HTTP",
      message = message,
      lsp_client = { name = "Kulala" },
    })
  end
  active[#active + 1] = record

  local config_ok, config = pcall(function() return require("kulala.config").get() end)
  local timeout = config_ok and config.kulala_core and tonumber(config.kulala_core.timeout) or nil
  if timeout and timeout > 0 then
    vim.defer_fn(function()
      if not record.done then finish(record, "Timed out") end
    end, timeout + 250)
  end
end

---@param data? { response?: Response }
function M.complete(data)
  local response = type(data) == "table" and data.response or {}
  local record = matching_record(response)
  if not record then return end
  response._kulala_source_buf = record.identity.source_buf
  response._kulala_source_path = record.identity.source_path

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
