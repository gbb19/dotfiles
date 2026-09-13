local M = {}

function M.valid(value)
  return type(value) == "table"
    and value.version == 1
    and type(value.colorscheme) == "string"
    and value.colorscheme:match("^[%w_.-]+$") ~= nil
    and (value.background == "dark" or value.background == "light")
end

function M.read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local raw = file:read(4097)
  file:close()
  if not raw or #raw > 4096 then return nil, "Invalid theme preference" end
  local ok, value = pcall(vim.json.decode, raw)
  if not ok or not M.valid(value) then return nil, "Invalid theme preference" end
  return value
end

---One small preference record; concurrent explicit selections use last-writer-wins.
---Never write during preview or exit. Same-directory atomic replacement prevents
---other Neovim instances from observing partial JSON.
function M.write(path, value)
  if not M.valid(value) then return false, "Invalid theme preference" end
  local parent = vim.fs.dirname(path)
  local made, err = pcall(vim.fn.mkdir, parent, "p", 448)
  if not made then return false, tostring(err) end
  local temporary = ("%s.%d.%s.tmp"):format(path, vim.fn.getpid(), tostring(vim.uv.hrtime()))
  local fd, open_error = vim.uv.fs_open(temporary, "wx", 384)
  if not fd then return false, open_error end
  local data = vim.json.encode(value) .. "\n"
  local written, write_error = vim.uv.fs_write(fd, data, 0)
  local synced, sync_error = vim.uv.fs_fsync(fd)
  local closed, close_error = vim.uv.fs_close(fd)
  if written ~= #data or not synced or not closed then
    vim.uv.fs_unlink(temporary)
    return false, write_error or sync_error or close_error or "Incomplete theme preference write"
  end
  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then vim.uv.fs_unlink(temporary) end
  return renamed == true, rename_error
end

return M
