local M = {}

local function path(root)
  local directory = vim.g.python_env_test_state_directory or vim.fs.joinpath(vim.fn.stdpath("state"), "python-envs")
  return vim.fs.joinpath(directory, vim.fn.sha256(root) .. ".json")
end

---@param root string Canonical workspace root
---@return string|false|nil venv
---@return string? error
function M.read(root)
  local file = io.open(path(root), "rb")
  if not file then return nil end
  local raw = file:read(16385)
  file:close()
  if not raw or #raw > 16384 then return nil, "Invalid Python environment preference" end
  local ok, value = pcall(vim.json.decode, raw)
  if
    not ok
    or type(value) ~= "table"
    or value.version ~= 1
    or value.root ~= root
    or (value.venv ~= false and (type(value.venv) ~= "string" or vim.fn.isabsolutepath(value.venv) ~= 1))
  then
    return nil, "Invalid Python environment preference"
  end
  return value.venv
end

---Explicit choices use last-writer-wins, independently for each workspace.
---@param root string
---@param venv string|false
---@return boolean saved
---@return string? error
function M.write(root, venv)
  local target = path(root)
  local made, err = pcall(vim.fn.mkdir, vim.fs.dirname(target), "p", 448)
  if not made then return false, tostring(err) end
  local temporary = ("%s.%d.%s.tmp"):format(target, vim.fn.getpid(), tostring(vim.uv.hrtime()))
  local fd, open_error = vim.uv.fs_open(temporary, "wx", 384)
  if not fd then return false, open_error end
  local data = vim.json.encode({ version = 1, root = root, venv = venv }) .. "\n"
  local written, write_error = vim.uv.fs_write(fd, data, 0)
  local synced, sync_error = vim.uv.fs_fsync(fd)
  local closed, close_error = vim.uv.fs_close(fd)
  if written ~= #data or not synced or not closed then
    vim.uv.fs_unlink(temporary)
    return false, write_error or sync_error or close_error or "Incomplete Python preference write"
  end
  local renamed, rename_error = vim.uv.fs_rename(temporary, target)
  if not renamed then vim.uv.fs_unlink(temporary) end
  return renamed == true, rename_error
end

return M
