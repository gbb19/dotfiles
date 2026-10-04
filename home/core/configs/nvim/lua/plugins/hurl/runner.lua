-- lua/plugins/hurl/runner.lua
-- Asynchronous execution engine for Hurl CLI with Fidget progress and entry targeting.

local M = {}

local active_jobs = {}
local active_handles = {}

local HTTP_METHODS = {
  GET = true,
  POST = true,
  PUT = true,
  DELETE = true,
  PATCH = true,
  HEAD = true,
  OPTIONS = true,
  CONNECT = true,
  TRACE = true,
}

---Detect if line starts an HTTP request entry.
---@param line string
---@return string|nil method
local function is_method_line(line)
  local method = line:match("^%s*([A-Z]+)%s+https?://") or line:match("^%s*([A-Z]+)%s+{{")
  if method and HTTP_METHODS[method] then
    return method
  end
  return nil
end

---Find the 1-based entry index and title at or before the given line.
---@param bufnr integer
---@param cursor_line integer 1-based
---@return integer entry_index, string entry_title, integer entry_start_line
function M.detect_entry(bufnr, cursor_line)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local current_entry = 1
  local target_entry = 1
  local target_title = "Entry 1"
  local target_start_line = 1

  local last_comment = nil
  for idx, line in ipairs(lines) do
    local comment = line:match("^%s*#%s*(.-)%s*$")
    if comment and comment ~= "" then
      last_comment = comment
    end

    local method = is_method_line(line)
    if method then
      if idx <= cursor_line then
        target_entry = current_entry
        target_title = last_comment or (method .. " " .. (line:match("https?://(%S+)") or line:match("{{(%S+)}}") or ""))
        target_start_line = idx
      end
      current_entry = current_entry + 1
      last_comment = nil
    end
  end

  return math.max(1, target_entry), target_title, target_start_line
end

---Ensure the buffer is saved or write to a temporary file if modified/unnamed.
---@param bufnr integer
---@return string file_path, boolean is_temp
local function prepare_file(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path ~= "" and vim.fn.filereadable(path) == 1 and not vim.bo[bufnr].modified then
    return path, false
  end

  -- Write current buffer content to a temporary file
  local temp_dir = vim.fn.tempname()
  vim.fn.mkdir(temp_dir, "p")
  local temp_file = vim.fs.joinpath(temp_dir, "request.hurl")
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  vim.fn.writefile(lines, temp_file)
  return temp_file, true
end

---Execute hurl asynchronously.
---@param opts { bufnr: integer, args: string[], title: string, source_line: integer, on_complete?: fun(result: table) }
local function execute(opts)
  local ok_sec, sec = pcall(require, "core.workspace_security")
  if ok_sec and sec.require_trusted and not sec.require_trusted("Hurl execution") then
    return
  end

  if vim.fn.executable("hurl") == 0 then
    require("core.notify").notify("hurl_not_installed", "Ensure 'hurl' is in your PATH", { title = "Hurl" })
    return
  end

  local bufnr = opts.bufnr
  local file_path, is_temp = prepare_file(bufnr)
  local source_path = vim.api.nvim_buf_get_name(bufnr)

  local env_mod = require("plugins.hurl.environment")
  local env_flags = env_mod.flags(bufnr)

  local cmd = { "hurl" }
  vim.list_extend(cmd, env_flags)
  vim.list_extend(cmd, opts.args)
  cmd[#cmd + 1] = file_path

  local start_time = vim.uv.hrtime()

  -- Fidget progress integration
  local progress_handle = nil
  local ok_fidget, fidget = pcall(require, "fidget.progress")
  if ok_fidget then
    progress_handle = fidget.handle.create({
      title = "Hurl",
      message = ("Running %s..."):format(opts.title),
      lsp_client = { name = "hurl" },
    })
  end

  local stdout_chunks = {}
  local stderr_chunks = {}

  local job = vim.system(cmd, {
    text = true,
    stdout = function(_, data)
      if data then stdout_chunks[#stdout_chunks + 1] = data end
    end,
    stderr = function(_, data)
      if data then stderr_chunks[#stderr_chunks + 1] = data end
    end,
  }, function(obj)
    local elapsed_ms = (vim.uv.hrtime() - start_time) / 1e6
    active_jobs[bufnr] = nil

    if is_temp then
      pcall(vim.fn.delete, vim.fs.dirname(file_path), "rf")
    end

    vim.schedule(function()
      if progress_handle then
        local status_msg = obj.code == 0 and ("Success (%.0fms)"):format(elapsed_ms) or ("Failed (%d)"):format(obj.code)
        pcall(function()
          progress_handle:report({ message = status_msg })
          progress_handle:finish()
        end)
      end

      local stdout = table.concat(stdout_chunks, "")
      if stdout == "" and obj.stdout then stdout = obj.stdout end
      local stderr = table.concat(stderr_chunks, "")
      if stderr == "" and obj.stderr then stderr = obj.stderr end

      local results = require("plugins.hurl.results")
      local entry = results.display({
        source_buf = bufnr,
        source_path = source_path,
        source_line = opts.source_line,
        stdout = stdout,
        stderr = stderr,
        exit_code = obj.code,
        duration_ms = elapsed_ms,
        title = opts.title,
      })

      if opts.on_complete then
        opts.on_complete(entry)
      end
    end)
  end)

  active_jobs[bufnr] = job
  return job
end

---Run the request entry currently under the cursor.
---@param bufnr? integer
function M.run_entry(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cursor_win = vim.api.nvim_get_current_win()
  local cursor_line = vim.api.nvim_win_get_cursor(cursor_win)[1]

  local entry_idx, title, start_line = M.detect_entry(bufnr, cursor_line)
  return execute({
    bufnr = bufnr,
    args = { "--from-entry", tostring(entry_idx), "--to-entry", tostring(entry_idx), "--verbose" },
    title = title,
    source_line = start_line,
  })
end

---Run all requests in the buffer.
---@param bufnr? integer
function M.run_file(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return execute({
    bufnr = bufnr,
    args = { "--verbose" },
    title = vim.fs.basename(vim.api.nvim_buf_get_name(bufnr)) or "All Requests",
    source_line = 1,
  })
end

---Run requests in test mode (validates all asserts).
---@param bufnr? integer
function M.run_test(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return execute({
    bufnr = bufnr,
    args = { "--test" },
    title = "[Test Mode] " .. (vim.fs.basename(vim.api.nvim_buf_get_name(bufnr)) or "Hurl Test"),
    source_line = 1,
  })
end

---Export current file/entry as a cURL command into the system clipboard.
---@param bufnr? integer
function M.copy_curl(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ok_sec, sec = pcall(require, "core.workspace_security")
  if ok_sec and sec.require_trusted and not sec.require_trusted("Hurl cURL export") then
    return
  end

  if vim.fn.executable("hurl") == 0 then
    require("core.notify").notify("hurl_not_installed")
    return
  end

  local file_path, is_temp = prepare_file(bufnr)
  local env_flags = require("plugins.hurl.environment").flags(bufnr)
  local cmd = { "hurl" }
  vim.list_extend(cmd, env_flags)
  vim.list_extend(cmd, { "--curl", "-" })
  cmd[#cmd + 1] = file_path

  vim.system(cmd, { text = true }, function(obj)
    if is_temp then pcall(vim.fn.delete, vim.fs.dirname(file_path), "rf") end
    vim.schedule(function()
      if obj.code == 0 and obj.stdout and obj.stdout ~= "" then
        vim.fn.setreg("+", obj.stdout)
        vim.fn.setreg('"', obj.stdout)
        require("core.notify").notify("hurl_result_active", "Copied cURL command to clipboard", { title = "Hurl" })
      else
        require("core.notify").notify(
          "hurl_request_cancel_failed",
          obj.stderr ~= "" and obj.stderr or "Could not export as cURL",
          { title = "Hurl" }
        )
      end
    end)
  end)
end

---Cancel active running job for a buffer.
---@param bufnr? integer
function M.cancel(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local job = active_jobs[bufnr]
  if job then
    pcall(function() job:kill(15) end)
    active_jobs[bufnr] = nil
    require("core.notify").notify("hurl_result_deleted", "Cancelled Hurl execution", { title = "Hurl" })
  end
end

return M
