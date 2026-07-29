-- Read-only database components for statusline and winbar integrations.

local M = {}

local result_filetypes = {
  database_result = true,
  database_explain = true,
}

---@param bytes number
---@return string
function M.format_bytes(bytes)
  bytes = math.max(0, math.floor(tonumber(bytes) or 0))
  if bytes < 1024 then return ("%d B"):format(bytes) end
  if bytes < 1024 * 1024 then return ("%.1f KiB"):format(bytes / 1024) end
  return ("%.2f MiB"):format(bytes / (1024 * 1024))
end

local function is_production(name)
  return type(name) == "string" and name:lower():find("prod", 1, true) ~= nil
end

---Resolve the SQL buffer represented by an SQL editor or result buffer.
---@param bufnr? integer
---@return integer|nil
function M.target_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  if vim.bo[bufnr].filetype == "sql" then return bufnr end
  if not result_filetypes[vim.bo[bufnr].filetype] then return nil end

  local source_bufnr = tonumber(vim.b[bufnr].sql_source_buf)
  if source_bufnr and vim.api.nvim_buf_is_valid(source_bufnr) then return source_bufnr end

  local sql_path = vim.b[bufnr].sql_source_path
  if type(sql_path) ~= "string" or sql_path == "" then return nil end
  local sql_bufnr = vim.fn.bufnr(sql_path)
  if sql_bufnr == -1 or not vim.api.nvim_buf_is_valid(sql_bufnr) then return nil end
  return sql_bufnr
end

---@return string
function M.status()
  local target_bufnr = M.target_buffer()
  if not target_bufnr then return "" end

  local profile = vim.b[target_bufnr].db_profile
  local service = vim.b[target_bufnr].db_service
  if type(profile) ~= "string" or profile == "" then return "󰆼 NONE" end

  local name = profile:upper()
  local normalized_profile = profile:lower()
  if
    (normalized_profile == "default" or normalized_profile == "none")
    and type(service) == "string"
    and service ~= ""
  then
    name = service:upper()
  end

  local connection_status = vim.b[target_bufnr].db_connection_status or "connected"
  local suffix = ""
  if connection_status == "connecting" then
    suffix = " [connecting...]"
  elseif connection_status == "failed" then
    suffix = " [failed]"
  elseif connection_status == "connected" then
    suffix = " [connected]"
  end

  return "󰆼 " .. name .. suffix .. (is_production(name) and " WARNING" or "")
end

---@return string highlight_group
function M.color()
  local target_bufnr = M.target_buffer()
  if not target_bufnr then return "DiagnosticInfo" end

  local profile = vim.b[target_bufnr].db_profile
  if type(profile) ~= "string" or profile == "" then return "LualineGitBlame" end

  local connection_status = vim.b[target_bufnr].db_connection_status or "connected"
  if connection_status == "failed" then return "DiagnosticError" end
  if connection_status == "connecting" then return "DiagnosticWarn" end

  local service = vim.b[target_bufnr].db_service
  local name = profile
  if
    type(profile) == "string"
    and (profile:lower() == "default" or profile:lower() == "none")
    and type(service) == "string"
    and service ~= ""
  then
    name = service
  end
  return is_production(name) and "DiagnosticError" or "DiagnosticInfo"
end

---@return string
function M.runtime()
  local bufnr = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or not result_filetypes[vim.bo[bufnr].filetype] then return "" end

  local runtime = vim.b[bufnr].db_runtime
  if (type(runtime) ~= "string" or runtime == "") and type(vim.b[bufnr].db) == "table" then
    local raw_runtime = tonumber(vim.b[bufnr].db.runtime)
    if raw_runtime then runtime = string.format("%.3fs", raw_runtime) end
  end
  if type(runtime) ~= "string" or runtime == "" then return "" end

  local output_bytes = tonumber(vim.b[bufnr].db_output_bytes)
  if output_bytes == nil and type(vim.b[bufnr].db) == "table" then
    output_bytes = tonumber(vim.b[bufnr].db.output_bytes)
  end
  local output = output_bytes and (" | Output: " .. M.format_bytes(output_bytes)) or ""
  return "Exec: " .. runtime .. output
end

return M
