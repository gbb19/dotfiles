local M = {}

function M.copy_relative_path(path, base)
  local utils = require("core.notify")
  path = path or vim.api.nvim_buf_get_name(0)
  if path == "" then
    utils.notify("buffer_no_name")
    return nil
  end

  path = vim.fs.abspath(path)
  base = vim.fs.abspath(base or vim.uv.cwd())
  local relative_path = vim.fs.relpath(base, path) or path
  vim.fn.setreg("+", relative_path)
  vim.fn.setreg('"', relative_path)
  utils.notify("file_path_copied", relative_path)
  return relative_path
end

local function path_entry_exists(path)
  local ok, stat, err = pcall(vim.uv.fs_lstat, path)
  if not ok then return true end -- fail closed when the filesystem denies inspection
  if stat then return true end
  -- A missing entry is safe to create; every other lstat error must be treated
  -- as an occupied/unsafe target (including an unreadable parent or dangling
  -- symlink on platforms where lstat reports it).
  if err and not tostring(err):match("ENOENT") then return true end
  return vim.fn.filereadable(path) == 1 or vim.fn.isdirectory(path) == 1
end

local function loaded_buffer_owns_path(bufnr, path)
  for _, candidate in ipairs(vim.api.nvim_list_bufs()) do
    if candidate ~= bufnr and vim.api.nvim_buf_is_valid(candidate) then
      local candidate_name = vim.api.nvim_buf_get_name(candidate)
      if candidate_name ~= "" and vim.fs.normalize(candidate_name) == path then return true end
    end
  end
  return false
end

--- Rename a named buffer and its physical file without reloading or writing it.
---
--- `after_rename` runs only after the disk and in-memory names have changed. If
--- it errors, both names are restored and the original modified text/flag are
--- left untouched. A named buffer with no existing disk entry is deliberately
--- treated as an in-memory rename; callers may explicitly write it afterwards.
---@param bufnr integer
---@param new_path string
---@param opts? table
---@return boolean, string|nil
function M.rename_buffer_to(bufnr, new_path, opts)
  opts = opts or {}
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    return false, "Invalid buffer"
  end
  if type(new_path) ~= "string" or vim.trim(new_path) == "" then
    return false, "Invalid target path"
  end
  local current_path = vim.api.nvim_buf_get_name(bufnr)
  if current_path == "" then
    return false, "Buffer has no name"
  end
  current_path = vim.fs.normalize(current_path)
  new_path = vim.fs.normalize(new_path)
  if new_path == current_path then return false, "same path" end

  local new_filename = vim.fn.fnamemodify(new_path, ":t")
  if path_entry_exists(new_path) or loaded_buffer_owns_path(bufnr, new_path) then
    return false, "file_already_exists:" .. new_filename
  end

  local has_file = path_entry_exists(current_path)
  if has_file then
    local success, err = os.rename(current_path, new_path)
    if not success then return false, tostring(err) end
  end

  local saved_eventignore = vim.o.eventignore
  local original_buflisted = vim.bo[bufnr].buflisted
  local renamed_in_memory = false
  local ok, err = xpcall(function()
    vim.o.eventignore = "all"
    vim.api.nvim_buf_set_name(bufnr, new_path)
    renamed_in_memory = true

    -- Never reload or implicitly write here.  Both operations can discard the
    -- caller's unsaved text.  A caller handling a newly named scratch buffer
    -- can opt into an explicit write after this transaction succeeds.
    vim.bo[bufnr].buflisted = opts.buflisted ~= false

    if opts.after_rename then opts.after_rename(bufnr, new_path, has_file) end
  end, debug.traceback)
  vim.o.eventignore = saved_eventignore

  if not ok then
    if renamed_in_memory and vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.api.nvim_buf_set_name, bufnr, current_path)
      pcall(function() vim.bo[bufnr].buflisted = original_buflisted end)
    end
    if has_file then pcall(os.rename, new_path, current_path) end
    return false, tostring(err)
  end

  return true, nil
end

function M.rename_current_buffer(opts)
  opts = opts or {}
  local notify = require("core.notify")
  local bufnr = vim.api.nvim_get_current_buf()
  local current_path = vim.api.nvim_buf_get_name(bufnr)
  if current_path == "" then
    notify.notify("buffer_no_name")
    return
  end

  local current_filename = vim.fn.fnamemodify(current_path, ":t")
  local display_name = opts.display_name
      and opts.display_name(current_filename)
    or current_filename

  vim.ui.input({
    prompt = opts.prompt or "Rename file/buffer to: ",
    default = display_name,
  }, function(input)
    if not input or vim.trim(input) == "" then return end

    local directory = vim.fn.fnamemodify(current_path, ":h")
    local extension = vim.fn.fnamemodify(current_path, ":e")
    local new_filename
    if opts.build_filename then
      new_filename = opts.build_filename(input, current_filename, extension)
    else
      new_filename = input:gsub("[^%w%s._-]", "")
      if extension ~= "" and not new_filename:match("%." .. extension .. "$") then
        new_filename = new_filename .. "." .. extension
      end
    end

    local new_path = vim.fs.normalize(directory .. "/" .. new_filename)
    if new_path == current_path then return end

    local ok, err = M.rename_buffer_to(bufnr, new_path, {
      buflisted = opts.buflisted,
      after_rename = opts.after_rename,
    })
    if not ok then
      if err and err:match("^file_already_exists:") then
        notify.notify("file_already_exists", new_filename)
      elseif err ~= "same path" then
        notify.notify("error_disk_rename", tostring(err))
      end
      return
    end

    notify.notify("buffer_renamed", new_filename)
  end)
end

return M
