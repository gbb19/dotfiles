-- Database result export to CSV and JSON.

local M = {}

local function run_export_async(db_url, is_json, query, action_title, execution)
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] end
  local db = require("plugins.database.db")
  local bufnr = execution and execution.bufnr or vim.api.nvim_get_current_buf()
  if not db_url or db_url == "" then
    require("core.notify").notify("db_no_connection")
    return
  end
  execution = execution or db.capture_execution(bufnr, db_url)
  if not execution or not db.execution_is_current(execution) then return end

  local shared = require("plugins.database.shared")
  local adapter = shared.get_adapter(db_url)
  if not adapter then
    require("core.notify").notify("db_query_failed", "Unsupported database adapter")
    return
  end

  local db_service = vim.b[bufnr].db_service or ""
  local label = db_service ~= "" and db_service or shared.get_service_name(db_url)

  local handle
  local ok, fidget_progress = pcall(require, "fidget.progress")
  if ok then
    handle = fidget_progress.handle.create({
      title = string.format("DB [%s]", label),
      message = action_title or "Processing...",
      lsp_client = { name = "Database" },
    })
  end

  local function finish(message)
    if not handle then return end
    handle.message = message
    vim.defer_fn(function()
      pcall(function() handle:finish() end)
    end, 1500)
  end

  local format = adapter == "mysql" and "machine" or "csv"
  local spec, build_error = shared.build_process(db_url, { format = format })
  if not spec then
    require("core.notify").notify("db_query_failed", build_error)
    finish("Failed")
    return
  end

  require("plugins.database.runner").run(spec, {
    bufnr = bufnr,
    scope = "export",
    stdin = query,
  }, function(result)
    if not db.execution_is_current(execution) then
      finish("Cancelled")
      return
    end
    if result.output_limit then
      require("core.notify").notify("db_output_limit")
      finish("Stopped: output too large")
      return
    elseif result.timed_out then
      require("core.notify").notify("db_query_timeout")
      finish("Timed out")
      return
    elseif result.cancelled or result.missing or result.busy then
      finish(result.cancelled and "Cancelled" or "Failed")
      return
    elseif result.code ~= 0 then
      local err = require("plugins.database.uri").redact(result.stderr or "", db_url)
      require("core.notify").notify("db_query_failed", err:sub(1, 200))
      finish("Failed")
      return
    end

    local delimited = require("plugins.database.delimited")
    local rows = adapter == "mysql" and delimited.parse_mysql_tsv(result.stdout or "")
      or delimited.parse_csv(result.stdout or "")
    if #rows == 0 then
      finish("Done: no rows")
      return
    end
    local output = is_json and delimited.to_json(rows) or delimited.to_csv(rows)
    if is_json then
      require("core.notify").notify("db_copied_json")
      finish("Copied JSON!")
    else
      require("core.notify").notify("db_copied_csv")
      finish("Copied CSV!")
    end
    vim.fn.setreg("+", output)
  end)
end

--- Copy SQL results directly to clipboard as CSV.
--- @param get_sql_block fun(): integer, integer, string[]
function M.copy_block_as_csv(get_sql_block)
  local bufnr = vim.api.nvim_get_current_buf()
  local db_url = vim.b[bufnr].db
  local execution = require("plugins.database.db").capture_execution(bufnr, db_url)

  local mode = vim.fn.mode()
  local is_visual = mode:match("[vV\16]") ~= nil
  if is_visual then vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<ESC>", true, false, true), "x", false) end

  local lines
  if is_visual then
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  else
    local _, _, block_lines = get_sql_block()
    lines = block_lines
  end

  local query = table.concat(lines, "\n")

  require("plugins.database.safety").confirm(
    bufnr,
    db_url,
    "Copy CSV results",
    function() run_export_async(db_url, false, query, "Exporting CSV...", execution) end
  )
end

--- Copy SQL results directly to clipboard as formatted JSON.
--- @param get_sql_block fun(): integer, integer, string[]
function M.copy_block_as_json(get_sql_block)
  local bufnr = vim.api.nvim_get_current_buf()
  local db_url = vim.b[bufnr].db
  local execution = require("plugins.database.db").capture_execution(bufnr, db_url)

  local mode = vim.fn.mode()
  local is_visual = mode:match("[vV\16]") ~= nil
  if is_visual then vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<ESC>", true, false, true), "x", false) end

  local lines
  if is_visual then
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  else
    local _, _, block_lines = get_sql_block()
    lines = block_lines
  end

  local query = table.concat(lines, "\n")

  require("plugins.database.safety").confirm(
    bufnr,
    db_url,
    "Copy JSON results",
    function() run_export_async(db_url, true, query, "Exporting JSON...", execution) end
  )
end

local function format_sql_value(value, empty_is_null)
  if (empty_is_null and value == "") or value:upper() == "NULL" then
    return "NULL"
  elseif value:match("^%-?%d+%.?%d*$") or value:lower() == "true" or value:lower() == "false" then
    return value
  end
  return "'" .. value:gsub("'", "''") .. "'"
end

--- Build an SQL IN condition from raw result values.
--- @param column_name string
--- @param values string[]
--- @return string
function M.build_in_clause(column_name, values)
  local formatted_items = {}
  for _, value in ipairs(values) do
    formatted_items[#formatted_items + 1] = format_sql_value(value, false)
  end
  local prefix = column_name ~= "" and (column_name .. " ") or ""
  return prefix .. "IN (" .. table.concat(formatted_items, ", ") .. ")"
end

--- Build SQL INSERT statements from raw result rows.
--- @param table_name string
--- @param column_names string[]
--- @param rows string[][]
--- @return string
function M.build_insert(table_name, column_names, rows)
  local value_tuples = {}
  for _, row in ipairs(rows) do
    local formatted_cells = {}
    for index = 1, #column_names do
      formatted_cells[index] = format_sql_value(row[index] or "", true)
    end
    value_tuples[#value_tuples + 1] = "  (" .. table.concat(formatted_cells, ", ") .. ")"
  end
  return string.format(
    "INSERT INTO %s (%s) VALUES\n%s;",
    table_name,
    table.concat(column_names, ", "),
    table.concat(value_tuples, ",\n")
  )
end

local function format_csv_field(value)
  if not value then return "" end
  if value:match('[",\n\r]') then return '"' .. value:gsub('"', '""') .. '"' end
  return value
end

--- Build CSV from result headers and raw rows.
--- @param column_names string[]
--- @param rows string[][]
--- @return string
function M.build_csv(column_names, rows)
  local csv_lines = {}
  local formatted_headers = {}
  for _, column in ipairs(column_names) do
    formatted_headers[#formatted_headers + 1] = format_csv_field(column)
  end
  csv_lines[#csv_lines + 1] = table.concat(formatted_headers, ",")

  for _, row in ipairs(rows) do
    local formatted_row = {}
    for index = 1, #column_names do
      formatted_row[index] = format_csv_field(row[index] or "")
    end
    csv_lines[#csv_lines + 1] = table.concat(formatted_row, ",")
  end
  return table.concat(csv_lines, "\n")
end

--- Build formatted JSON objects from result headers and raw rows.
--- @param column_names string[]
--- @param rows string[][]
--- @return string
function M.build_json(column_names, rows)
  local tabular = { column_names }
  for _, row in ipairs(rows) do
    tabular[#tabular + 1] = row
  end
  return require("plugins.database.delimited").to_json(tabular)
end

return M
