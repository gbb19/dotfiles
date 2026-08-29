-- Database query execution and safety guardrails.
-- SQL block parsing, execution, safety guardrails, and data exporting.

local M = {}
local sql = require("plugins.database.sql")

local function query_snippet(lines)
  for _, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if trimmed ~= "" and not vim.startswith(trimmed, "--") and not vim.startswith(trimmed, "/*") then
      local snippet = trimmed:gsub("%s+", " "):sub(1, 30)
      snippet = snippet:gsub("[^%w%s_-]", ""):gsub("%s+", "_")
      return snippet ~= "" and snippet or "query"
    end
  end
  return "query"
end

local function active_connection(bufnr)
  local status = vim.b[bufnr].db_connection_status
  if status == "connecting" then
    require("core.notify").notify("db_connecting")
    return nil
  end
  if status == "failed" then
    require("core.notify").notify("db_connection_blocked")
    return nil
  end

  local db_url = vim.b[bufnr].db
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] end
  if not db_url or db_url == "" then
    require("core.notify").notify("db_no_connection")
    return nil
  end
  return db_url
end

local function output_lines(output)
  local lines = vim.split(output or "", "\n", { plain = true })
  while #lines > 1 and lines[#lines] == "" do
    table.remove(lines)
  end
  return lines
end

--- Flash highlight lines temporarily in buffer to indicate execution
local function flash_highlight(bufnr, start_line, end_line)
  local ns = vim.api.nvim_create_namespace("db_flash")
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  for line = start_line - 1, end_line - 1 do
    vim.hl.range(bufnr, ns, "Visual", { line, 0 }, { line, -1 })
  end
  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1) end
  end, 150)
end

--- Extract the logical SQL block surrounding the cursor.
--- SQL blocks are delimited by semicolons or double newlines.
--- @return integer, integer, string[]  start_line, end_line, lines
function M.get_sql_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor_row = vim.api.nvim_win_get_cursor(0)[1]
  local total_lines = vim.api.nvim_buf_line_count(bufnr)
  local start_line, end_line = sql.find_block(
    total_lines,
    cursor_row,
    function(line) return vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1] end
  )
  local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  return start_line, end_line, lines
end

--- Asynchronously execute raw SQL and present its output in the database result pane.
--- @param db_url string|table
--- @param query_text string
--- @param bufnr integer
--- @param query_snippet? string
function M.run_query_async(db_url, query_text, bufnr, query_snippet)
  db_url = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  if not db_url or db_url == "" then
    require("core.notify").notify("db_no_connection")
    return
  end

  local db = require("plugins.database.db")
  local execution = db.capture_execution(bufnr, db_url)
  if not execution then
    require("core.notify").notify("db_no_connection")
    return
  end

  local safety = require("plugins.database.safety")
  return safety.confirm(bufnr, db_url, "Execute SQL", function()
    -- The production confirmation may have waited for user input.  Recheck
    -- the source identity at the actual process boundary so a deleted buffer
    -- or switched profile cannot execute this captured SQL/URL.
    if not db.execution_is_current(execution) then return end
    query_snippet = query_snippet or "query"
    query_snippet = query_snippet:gsub("[^%w%s_-]", ""):gsub("%s+", "_")
    if query_snippet == "" then query_snippet = "query" end

    local sql_source_path = (bufnr and vim.api.nvim_buf_is_valid(bufnr)) and vim.api.nvim_buf_get_name(bufnr) or ""
    local shared = require("plugins.database.shared")
    local result_manager = require("plugins.database.results")
    local db_service = (bufnr and vim.api.nvim_buf_is_valid(bufnr)) and (vim.b[bufnr].db_service or "") or ""
    local label = db_service ~= "" and db_service or shared.get_service_name(db_url)

    local handle
    local request

    local function finish(message)
      if not handle then return end
      handle.message = message
      vim.defer_fn(function()
        pcall(function() handle:finish() end)
      end, 1500)
    end

    local spec, build_error = shared.build_process(db_url, { format = "table" })
    if not spec then
      require("core.notify").notify("db_query_failed", build_error)
      finish("Failed")
      return
    end

    local start_time = vim.uv.hrtime()
    return require("plugins.database.runner").run(spec, {
      bufnr = bufnr,
      scope = "query",
      stdin = query_text,
      on_start = function()
        request = result_manager.reserve(bufnr, sql_source_path)
        local ok, fidget_progress = pcall(require, "fidget.progress")
        if ok then
          handle = fidget_progress.handle.create({
            title = string.format("DB [%s]", label),
            message = string.format("Running query #%d...", request.counter),
            lsp_client = { name = "Database" },
          })
        end
      end,
    }, function(result)
      local elapsed = (vim.uv.hrtime() - start_time) / 1e9
      local runtime_str = string.format("%.3fs", elapsed)
      local function release_request()
        if request then
          result_manager.release(request, {
            open = bufnr ~= nil and vim.api.nvim_buf_is_valid(bufnr) and result_manager.is_source_active(bufnr),
          })
        end
      end
      if not db.execution_is_current(execution) then
        release_request()
        finish("Cancelled")
        return
      end
      if result.output_limit then
        release_request()
        require("core.notify").notify("db_output_limit")
        finish("Stopped: output too large")
        return
      elseif result.timed_out then
        release_request()
        require("core.notify").notify("db_query_timeout")
        finish("Timed out")
        return
      elseif result.cancelled then
        release_request()
        finish("Cancelled")
        return
      elseif result.missing or result.busy then
        release_request()
        finish("Failed")
        return
      end

      local stderr = vim.trim(result.stderr or "")
      local stdout = vim.trim(result.stdout or "")
      local output_bytes = #(result.stdout or "")
      local has_error = result.code ~= 0
        or stderr:find("ERROR:", 1, true)
        or stderr:find("Error:", 1, true)
        or stderr:find("FATAL:", 1, true)
        or stdout:find("ERROR:", 1, true)
        or stdout:find("Error:", 1, true)
        or stdout:find("FATAL:", 1, true)

      if has_error then
        release_request()
        local err_msg = stderr ~= "" and stderr or (stdout ~= "" and stdout or "Query execution failed.")
        err_msg = require("plugins.database.uri").redact(err_msg, db_url)
        require("core.notify").notify("db_query_failed", err_msg:sub(1, 300))
        finish("Failed (" .. runtime_str .. ")")
        return
      end

      if
        stdout == ""
        or stdout:match("^%(0 rows?%)$")
        or stdout:match("^UPDATE %d+$")
        or stdout:match("^INSERT %d+")
        or stdout:match("^DELETE %d+$")
      then
        release_request()
        local size = require("plugins.database.statusline").format_bytes(output_bytes)
        local detail = stdout ~= "" and (stdout .. " | Exec: " .. runtime_str .. " | Output: " .. size)
          or ("Exec: " .. runtime_str .. " | Output: " .. size)
        require("core.notify").notify("db_query_success_empty", detail)
        finish("Done (" .. runtime_str .. ")")
        return
      end

      result_manager.create({
        source_buf = bufnr,
        source_path = sql_source_path,
        title = query_snippet,
        lines = output_lines(result.stdout),
        runtime = runtime_str,
        output_bytes = output_bytes,
        filetype = "database_result",
        open = bufnr ~= nil and result_manager.is_source_active(bufnr),
        request = request,
      })
      pcall(function() require("lualine").refresh() end)
      finish("Done (" .. runtime_str .. ")")
    end)
  end)
end

--- Execute current SQL block under cursor
function M.run_sql_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local db_url = active_connection(bufnr)
  if not db_url then return end

  local start_line, end_line, lines = M.get_sql_block()
  if not lines or #lines == 0 then return end
  local query_text = table.concat(lines, "\n")

  flash_highlight(bufnr, start_line, end_line)
  M.run_query_async(db_url, query_text, bufnr, query_snippet(lines))
end

function M.run_visual_selection()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.mode()
  local first = vim.fn.getpos("v")
  local last = vim.fn.getpos(".")
  local lines = vim.fn.getregion(first, last, { type = mode })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
  if not lines or #lines == 0 then return end

  local db_url = active_connection(bufnr)
  if not db_url then return end
  local query_text = table.concat(lines, "\n")
  local start_line = math.min(first[2], last[2])
  local end_line = math.max(first[2], last[2])
  flash_highlight(bufnr, start_line, end_line)
  M.run_query_async(db_url, query_text, bufnr, query_snippet(lines))
end

function M.copy_block_as_csv() return require("plugins.database.export").copy_block_as_csv(M.get_sql_block) end

function M.copy_block_as_json() return require("plugins.database.export").copy_block_as_json(M.get_sql_block) end

--- Run EXPLAIN ANALYZE on active SQL block and present performance insights floating window
--- @param verbose boolean|nil Whether to include VERBOSE in explain options
function M.explain_query(verbose)
  return require("plugins.database.explain").run(verbose, M.get_sql_block, flash_highlight)
end

return M
