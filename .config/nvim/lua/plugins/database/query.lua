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
    require("core.utils").notify("db_connecting")
    return nil
  end
  if status == "failed" then
    require("core.utils").notify("db_connection_blocked")
    return nil
  end

  local db_url = vim.b[bufnr].db
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] end
  if not db_url or db_url == "" then
    require("core.utils").notify("db_no_connection")
    return nil
  end
  return db_url
end

local function output_lines(output)
  local lines = vim.split(output or "", "\n", { plain = true })
  while #lines > 1 and lines[#lines] == "" do table.remove(lines) end
  return lines
end

--- Flash highlight lines temporarily in buffer to indicate execution
local function flash_highlight(bufnr, start_line, end_line)
  local ns = vim.api.nvim_create_namespace("db_flash")
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  for line = start_line - 1, end_line - 1 do
    vim.api.nvim_buf_add_highlight(bufnr, ns, "Visual", line, 0, -1)
  end
  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    end
  end, 150)
end

--- Prompts for confirmation if executing a write action on a production database
local function confirm_prod_action(action_name, callback)
  local bufnr = vim.api.nvim_get_current_buf()
  local db_url = vim.b[bufnr].db or ""
  if type(db_url) == "table" then
    db_url = db_url.url or db_url[1] or ""
  end

  local is_prod = db_url:match("prod") or db_url:match("production")
  if not is_prod then
    callback()
    return
  end

  vim.ui.input({
    prompt = string.format("WARNING: Production DB! Confirm '%s' by typing 'yes': ", action_name),
  }, function(input)
    if input and input:lower() == "yes" then
      callback()
    else
      require("core.utils").notify("db_operation_cancelled")
    end
  end)
end

--- Extract the logical SQL block surrounding the cursor.
--- SQL blocks are delimited by semicolons or double newlines.
--- @return integer, integer, string[]  start_line, end_line, lines
function M.get_sql_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor_row = vim.api.nvim_win_get_cursor(0)[1]
  local total_lines = vim.api.nvim_buf_line_count(bufnr)
  local start_line, end_line = sql.find_block(total_lines, cursor_row, function(line)
    return vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1]
  end)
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
    require("core.utils").notify("db_no_connection")
    return
  end

  query_snippet = query_snippet or "query"
  query_snippet = query_snippet:gsub("[^%w%s_-]", ""):gsub("%s+", "_")
  if query_snippet == "" then query_snippet = "query" end

  local sql_source_path = (bufnr and vim.api.nvim_buf_is_valid(bufnr)) and vim.api.nvim_buf_get_name(bufnr) or ""
  local shared = require("plugins.database.shared")
  local result_manager = require("plugins.database.results")
  local owner = result_manager.owner(bufnr, sql_source_path, false)
  local current_counter = owner and (owner.counter + 1) or 1

  -- Fidget progress spinner handle
  local db_service = (bufnr and vim.api.nvim_buf_is_valid(bufnr)) and (vim.b[bufnr].db_service or "") or ""
  local label = db_service ~= "" and db_service
    or (db_url:match("[?&]service=([^&#]+)") or db_url:match("^[^?#]*/([^/?#]+)") or "db")

  local handle = nil
  local ok, fidget_progress = pcall(require, "fidget.progress")
  if ok then
    handle = fidget_progress.handle.create({
      title      = string.format("DB [%s]", label),
      message    = string.format("Running query #%d...", current_counter),
      lsp_client = { name = "Database" },
    })
  end

  local cmd = shared.build_cli_cmd(db_url)
  local start_time = vim.uv.hrtime()

  return vim.system(cmd, { stdin = query_text, text = true }, vim.schedule_wrap(function(result)
    local elapsed = (vim.uv.hrtime() - start_time) / 1e9
    local runtime_str = string.format("%.3fs", elapsed)

    local stderr = result.stderr and vim.trim(result.stderr) or ""
    local stdout = result.stdout and vim.trim(result.stdout) or ""

    local has_error = result.code ~= 0
      or stderr:find("ERROR:") or stderr:find("Error:") or stderr:find("FATAL:")
      or stdout:find("ERROR:") or stdout:find("Error:") or stdout:find("FATAL:")

    if has_error then
      local err_msg = stderr ~= "" and stderr or (stdout ~= "" and stdout or "Query execution failed.")
      require("core.utils").notify("db_query_failed", err_msg:sub(1, 300))
      if handle then
        handle.message = "Failed (" .. runtime_str .. ")"
        vim.defer_fn(function() pcall(function() handle:finish() end) end, 1500)
      end
      return
    end

    if stdout == "" or stdout:match("^%(0 rows?%)$") or stdout:match("^UPDATE %d+$") or stdout:match("^INSERT %d+") or stdout:match("^DELETE %d+$") then
      local detail = stdout ~= "" and (stdout .. " | Exec: " .. runtime_str) or ("Exec: " .. runtime_str)
      require("core.utils").notify("db_query_success_empty", detail)
      if handle then
        handle.message = "Done (" .. runtime_str .. ")"
        vim.defer_fn(function() pcall(function() handle:finish() end) end, 1500)
      end
      return
    end

    result_manager.create({
      source_buf = bufnr,
      source_path = sql_source_path,
      title = query_snippet,
      lines = output_lines(result.stdout),
      runtime = runtime_str,
      filetype = "database_result",
      open = bufnr ~= nil and result_manager.is_source_active(bufnr),
    })
    pcall(function() require("lualine").refresh() end)

    if handle then
      handle.message = "Done (" .. runtime_str .. ")"
      vim.defer_fn(function() pcall(function() handle:finish() end) end, 1500)
    end
  end))
end

--- Execute current SQL block under cursor
function M.run_sql_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local db_url = active_connection(bufnr)
  if not db_url then return end

  local start_line, end_line, lines = M.get_sql_block()
  if not lines or #lines == 0 then return end
  local query_text = table.concat(lines, "\n")

  confirm_prod_action("Execute SQL block", function()
    flash_highlight(bufnr, start_line, end_line)
    M.run_query_async(db_url, query_text, bufnr, query_snippet(lines))
  end)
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
  confirm_prod_action("Run Visual Selection", function()
    local start_line = math.min(first[2], last[2])
    local end_line = math.max(first[2], last[2])
    flash_highlight(bufnr, start_line, end_line)
    M.run_query_async(db_url, query_text, bufnr, query_snippet(lines))
  end)
end

function M.copy_block_as_csv()
  return require("plugins.database.export").copy_block_as_csv(M.get_sql_block, confirm_prod_action)
end

function M.copy_block_as_json()
  return require("plugins.database.export").copy_block_as_json(M.get_sql_block, confirm_prod_action)
end

--- Run EXPLAIN ANALYZE on active SQL block and present performance insights floating window
--- @param verbose boolean|nil Whether to include VERBOSE in explain options
function M.explain_query(verbose)
  return require("plugins.database.explain").run(verbose, M.get_sql_block, flash_highlight)
end

return M
