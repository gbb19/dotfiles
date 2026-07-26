-- Durable source ownership for requests, independent of progress-handle lifetime.

local M = {}
local pending = {}
local next_id = 0
local DEFAULT_TTL_MS = 600000

local function normalize_path(path)
  if type(path) ~= "string" or path == "" then return "" end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function identity(request, source_buf)
  request = type(request) == "table" and request or {}
  source_buf = source_buf or vim.api.nvim_get_current_buf()
  local source_path = vim.api.nvim_buf_is_valid(source_buf)
      and normalize_path(vim.api.nvim_buf_get_name(source_buf))
    or ""
  local request_path = normalize_path(request.file)
  if request_path == "" then request_path = source_path end
  return {
    request_path = request_path,
    source_buf = source_buf,
    source_path = source_path,
    line = tonumber(request.show_icon_line_number) or tonumber(request.start_line) or 0,
    method = tostring(request.method or ""):upper(),
    name = tostring(request.name or ""),
  }
end

local function prune()
  local now = vim.uv.hrtime()
  for index = #pending, 1, -1 do
    if pending[index].expires_at <= now then table.remove(pending, index) end
  end
end

function M.start(request, source_buf, ttl_ms)
  prune()
  next_id = next_id + 1
  ttl_ms = math.max(tonumber(ttl_ms) or DEFAULT_TTL_MS, 1)
  local started_at = vim.uv.hrtime()
  local record = {
    id = next_id,
    identity = identity(request, source_buf),
    started_at = started_at,
    expires_at = started_at + ttl_ms * 1e6,
  }
  pending[#pending + 1] = record
  return record
end

local function matches(record, response)
  local item = record.identity
  local path = normalize_path(response.file)
  if path == "" then path = normalize_path(response.buf_name) end
  local line = tonumber(response.line) or 0
  local method = tostring(response.method or ""):upper()
  local name = tostring(response.name or "")
  local same_method = method == ""
    or item.method == ""
    or item.method == method
    or (item.method == "GRAPHQL" and method == "POST")
  return (path == "" or item.request_path == "" or item.request_path == path)
    and (line == 0 or item.line == 0 or item.line == line)
    and same_method
    and (name == "" or item.name == "" or item.name == name)
end

function M.attach(response)
  if type(response) ~= "table" then return nil end
  if response._kulala_context_id then
    return {
      id = response._kulala_context_id,
      identity = {
        source_buf = response._kulala_source_buf,
        source_path = response._kulala_source_path,
      },
    }
  end

  prune()
  local index
  for candidate, record in ipairs(pending) do
    if matches(record, response) then
      index = candidate
      break
    end
  end
  local has_identity = normalize_path(response.file) ~= ""
    or normalize_path(response.buf_name) ~= ""
    or tonumber(response.line) ~= nil
    or tostring(response.method or "") ~= ""
    or tostring(response.name or "") ~= ""
  index = index or (not has_identity and #pending > 0 and 1 or nil)
  if not index then return nil end

  local record = table.remove(pending, index)
  response._kulala_context_id = record.id
  response._kulala_source_buf = record.identity.source_buf
  response._kulala_source_path = record.identity.source_path
  return record
end

function M.expire(record)
  if not record then return end
  for index, candidate in ipairs(pending) do
    if candidate == record then
      table.remove(pending, index)
      return
    end
  end
end

M._test = {
  pending = pending,
  identity = identity,
  prune = prune,
}

return M
