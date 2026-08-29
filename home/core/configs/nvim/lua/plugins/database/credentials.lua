-- Private, process-scoped credential files for non-interactive CLI clients.

local M = {}

local function has_control_character(value) return value:find("%c") ~= nil end

local function create_file(suffix, contents)
  local path = vim.fs.joinpath(
    vim.fn.stdpath("run"),
    ("database-credential-%d-%d%s"):format(vim.fn.getpid(), vim.uv.hrtime(), suffix)
  )
  local fd, open_error = vim.uv.fs_open(path, "wx", 384) -- 0600 at creation
  if not fd then return nil, nil, tostring(open_error) end
  local written, write_error = vim.uv.fs_write(fd, contents, 0)
  vim.uv.fs_close(fd)
  if not written or written ~= #contents then
    pcall(vim.uv.fs_unlink, path)
    return nil, nil, tostring(write_error)
  end
  local function cleanup() pcall(vim.uv.fs_unlink, path) end
  return path, cleanup
end

---@param password string
---@return string|nil path
---@return function|nil cleanup
---@return string|nil error
function M.postgres_passfile(password)
  if has_control_character(password) then
    return nil, nil, "PostgreSQL password contains an unsupported control character"
  end
  local escaped = password:gsub("\\", "\\\\"):gsub(":", "\\:")
  return create_file(".pgpass", ("*:*:*:*:%s\n"):format(escaped))
end

---@param password string
---@return string|nil path
---@return function|nil cleanup
---@return string|nil error
function M.mysql_option_file(password)
  if has_control_character(password) then
    return nil, nil, "MySQL password contains an unsupported control character"
  end
  local escaped = password:gsub("\\", "\\\\"):gsub('"', '\\"')
  return create_file(".cnf", ('[client]\npassword="%s"\n'):format(escaped))
end

return M
