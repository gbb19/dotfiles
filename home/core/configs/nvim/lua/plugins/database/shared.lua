-- Shared database adapter and SQL utilities.
-- Shared utilities for columns.lua (completion) and init.lua (autocmds).
-- Centralises: adapter detection, URL parsing, alias resolution,
-- completion-item conversion, and active background job tracking.

local M = {}
local state = require("plugins.database.state")
local sql = require("plugins.database.sql")
local runner = require("plugins.database.runner")

-- ---------------------------------------------------------------------------
-- Adapter Registry
-- ---------------------------------------------------------------------------

local adapters = {
  postgres = require("plugins.database.adapters.postgres"),
  mysql = require("plugins.database.adapters.mysql"),
  sqlite = require("plugins.database.adapters.sqlite"),
}

--- Detect the database adapter from the db_url scheme.
--- @param db_url string
--- @return string|nil  "postgres" | "mysql" | "sqlite" | nil
function M.get_adapter(db_url)
  local url_str = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  local scheme = (url_str:match("^([%w%+%-]+)://") or ""):lower()
  if scheme == "postgresql" or scheme == "postgres" then
    return "postgres"
  elseif scheme == "mysql" or scheme == "mariadb" then
    return "mysql"
  elseif scheme == "sqlite" or scheme == "sqlite3" then
    return "sqlite"
  end
  return nil
end

--- Extract the primary service or database name from a DB connection URL, defaulting to profile_name.
--- @param db_url string|table
--- @param profile_name? string
--- @return string
function M.get_service_name(db_url, profile_name)
  if not db_url or db_url == "" then
    return (profile_name and profile_name ~= "" and profile_name:lower() ~= "default") and profile_name or "DB"
  end

  local url_str = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)

  -- 1. Check for explicit service= parameter in URL query string (e.g. postgresql://?service=user-service-dev)
  local service = url_str:match("[?&]service=([^&#]+)")
  if service and service ~= "" then return service end

  -- 2. Extract database name from URL path (e.g. postgresql://user:pass@host:5432/user_db)
  local dbname = url_str:match("^[^?#]*/([^/?#]+)")
  if dbname and dbname ~= "" and dbname ~= "postgres" and dbname ~= "mysql" then return dbname end

  -- 3. Fallback to profile_name if available and not generic "default"
  if profile_name and profile_name ~= "" and profile_name:lower() ~= "default" then return profile_name end

  return (dbname and dbname ~= "") and dbname or "DB"
end

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

--- Split "schema.table" into (schema, table).  Returns (nil, table) if no dot.
--- @param table_name string
--- @return string|nil, string
function M.split_table_name(table_name) return sql.split_table_name(table_name) end

--- Scan the buffer and resolve an alias to its full table name.
--- e.g. "sp" -> "warehousing.spare_part_inventory_aggregate"
--- @param bufnr integer
--- @param alias string
--- @return string  full table name (or alias as-is if not found)
function M.resolve_alias_in_buf(bufnr, alias)
  -- 1. Get the current cursor position in the active window (if it is displaying this buffer)
  local cursor_row = 1
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
    cursor_row = vim.api.nvim_win_get_cursor(win)[1]
  end

  local total_lines = vim.api.nvim_buf_line_count(bufnr)
  local start_line, end_line = sql.find_block(
    total_lines,
    cursor_row,
    function(line) return vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1] end
  )
  local block_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  return sql.resolve_alias(block_lines, alias)
end

-- ---------------------------------------------------------------------------
-- Quoting helper
-- ---------------------------------------------------------------------------

local reserved_keywords = {
  ["select"] = true,
  ["table"] = true,
  ["group"] = true,
  ["order"] = true,
  ["user"] = true,
  ["date"] = true,
  ["time"] = true,
  ["index"] = true,
  ["from"] = true,
  ["where"] = true,
  ["join"] = true,
  ["left"] = true,
  ["right"] = true,
  ["inner"] = true,
  ["outer"] = true,
  ["on"] = true,
  ["default"] = true,
  ["key"] = true,
  ["value"] = true,
}

--- Wraps an SQL identifier (column/table/schema name) in the database-specific quote character
--- if it is a reserved keyword, has uppercase letters, or has special characters.
--- @param name string
--- @param adapter string|nil
--- @return string
function M.quote_identifier(name, adapter)
  if not name or name == "" then return name end

  local a = adapters[adapter]
  local q = a and a.quote_char or '"'

  -- If it's already quoted, don't double quote
  if name:sub(1, 1) == q and name:sub(-1, -1) == q then return name end

  if reserved_keywords[name:lower()] or not name:match("^[a-z0-9_]+$") then return q .. name .. q end
  return name
end

-- ---------------------------------------------------------------------------
-- Async metadata fetchers
-- ---------------------------------------------------------------------------

--- Fetch columns for a table asynchronously and call on_done(rows | nil).
--- @param db_url string
--- @param table_name string
--- @param bufnr integer|nil
--- @param opts? { scope?: string }
--- @param on_done? function
function M.fetch_columns_async(db_url, table_name, bufnr, opts, on_done)
  db_url = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  if type(bufnr) == "function" then
    on_done = bufnr
    bufnr = vim.api.nvim_get_current_buf()
    opts = {}
  elseif type(opts) == "function" then
    on_done = opts
    opts = {}
  end
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local adapter_name = M.get_adapter(db_url)
  local adapter = adapters[adapter_name]
  if not adapter then
    on_done(nil)
    return
  end

  local spec, parse_fn = adapter.build_column(db_url, table_name)
  if not spec then
    on_done(nil)
    return
  end

  runner.run(spec, {
    bufnr = bufnr,
    scope = opts.scope or "metadata",
    stdin = spec.stdin,
    max_output_bytes = 2 * 1024 * 1024,
    timeout_ms = 10000,
  }, function(result)
    if result.code ~= 0 or result.output_limit or result.timed_out or not result.stdout or result.stdout == "" then
      on_done(nil)
      return
    end
    on_done(parse_fn(result.stdout))
  end)
end

--- Fetch all database tables asynchronously.
--- @param db_url string
--- @param bufnr integer|nil
--- @param opts? { scope?: string }
--- @param on_done? fun(tables: table[]|nil, result: table)
function M.fetch_tables_async(db_url, bufnr, opts, on_done)
  db_url = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  if type(bufnr) == "function" then
    on_done = bufnr
    bufnr = vim.api.nvim_get_current_buf()
    opts = {}
  elseif type(opts) == "function" then
    on_done = opts
    opts = {}
  end
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local adapter_name = M.get_adapter(db_url)
  local adapter = adapters[adapter_name]
  if not adapter then
    on_done(nil, { code = -1, stderr = "Unsupported database adapter", unsupported = true })
    return
  end

  local spec, parse_fn, build_error = adapter.build_tables(db_url)
  if not spec then
    on_done(nil, { code = -1, stderr = build_error or "Could not build database metadata process" })
    return
  end

  runner.run(spec, {
    bufnr = bufnr,
    scope = opts.scope or "metadata",
    stdin = spec.stdin,
    max_output_bytes = 2 * 1024 * 1024,
    timeout_ms = 10000,
  }, function(result)
    result = result or { code = -1, stderr = "Database metadata process returned no result" }
    if
      result.code ~= 0
      or result.output_limit
      or result.timed_out
      or result.cancelled
      or result.missing
      or result.busy
    then
      on_done(nil, result)
      return
    end
    local parsed, tables = pcall(parse_fn, result.stdout or "")
    if not parsed then
      result.parse_error = true
      result.stderr = tostring(tables)
      on_done(nil, result)
      return
    end
    on_done(tables or {}, result)
  end)
end

--- Fetch tables and all their columns in one background database process.
--- @param db_url string
--- @param bufnr integer|nil
--- @param on_done fun(metadata: table|nil, result: table)
function M.fetch_metadata_async(db_url, bufnr, on_done)
  db_url = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local adapter_name = M.get_adapter(db_url)
  local adapter = adapters[adapter_name]
  if not adapter or type(adapter.build_metadata) ~= "function" then
    on_done(nil, { code = -1, stderr = "Unsupported database metadata adapter", unsupported = true })
    return
  end

  local spec, parse_fn, build_error = adapter.build_metadata(db_url)
  if not spec then
    on_done(nil, { code = -1, stderr = build_error or "Could not build database metadata process" })
    return
  end

  runner.run(spec, {
    bufnr = bufnr,
    scope = "metadata_prefetch",
    stdin = spec.stdin,
    max_output_bytes = 8 * 1024 * 1024,
    timeout_ms = 30000,
  }, function(result)
    result = result or { code = -1, stderr = "Database metadata process returned no result" }
    if
      result.code ~= 0
      or result.output_limit
      or result.timed_out
      or result.cancelled
      or result.missing
      or result.busy
    then
      on_done(nil, result)
      return
    end
    local parsed, metadata = pcall(parse_fn, result.stdout or "")
    if not parsed then
      result.parse_error = true
      result.stderr = tostring(metadata)
      on_done(nil, result)
      return
    end
    on_done(metadata or { tables = {}, columns = {} }, result)
  end)
end

-- ---------------------------------------------------------------------------
-- Hover & Autocomplete formatters
-- ---------------------------------------------------------------------------

--- Format a list of column rows into display lines for the hover window.
--- @param rows table[]  list of { col, detail, desc }
--- @return string[]
function M.rows_to_display_lines(rows)
  if not rows or #rows == 0 then return {} end

  -- Pre-process rows to strip "nullable" and calculate actual widths
  local w_col, w_type, w_null = 6, 4, 4 -- visual width of "column", "type", "null"
  local processed = {}
  for _, r in ipairs(rows) do
    local typ = r.detail:gsub("%s*|%s*nullable", "")
    local nullable = (r.detail:match("nullable") and "YES" or "NO")
    w_col = math.max(w_col, vim.fn.strdisplaywidth(r.col))
    w_type = math.max(w_type, vim.fn.strdisplaywidth(typ))
    w_null = math.max(w_null, vim.fn.strdisplaywidth(nullable))
    table.insert(processed, {
      col = r.col,
      typ = typ,
      nullable = nullable,
      desc = r.desc,
    })
  end

  local lines = {}
  -- Build the line manually using spaces for padding based on visual display width
  local function pad(s, width)
    local sw = vim.fn.strdisplaywidth(s)
    if sw >= width then return s end
    return s .. string.rep(" ", width - sw)
  end

  table.insert(lines, pad("column", w_col) .. "  " .. pad("type", w_type) .. "  " .. pad("null", w_null))
  table.insert(
    lines,
    string.rep("─", w_col) .. "  " .. string.rep("─", w_type) .. "  " .. string.rep("─", w_null)
  )

  for _, r in ipairs(processed) do
    local line = pad(r.col, w_col) .. "  " .. pad(r.typ, w_type) .. "  " .. pad(r.nullable, w_null)
    if r.desc and r.desc ~= "" then line = line .. "  -- " .. r.desc end
    table.insert(lines, line)
  end
  return lines
end

--- Convert rows to blink.cmp CompletionItem list.
--- @param rows table[]
--- @param adapter string|nil
--- @return table[]
function M.rows_to_completion_items(rows, adapter)
  local items = {}
  for _, r in ipairs(rows) do
    local q_col = M.quote_identifier(r.col, adapter)
    table.insert(items, {
      label = q_col,
      kind = vim.lsp.protocol.CompletionItemKind.Field,
      detail = r.detail,
      documentation = (r.desc and r.desc ~= "") and { kind = "plaintext", value = r.desc } or nil,
      insertText = q_col,
      sortText = q_col,
    })
  end
  return items
end

--- Safely set a buffer into a window even if winfixbuf is enabled on that window
--- @param win integer
--- @param target_buf integer
--- @return boolean ok
function M.set_win_buf_safely(win, target_buf)
  return require("plugins.database.results").set_win_buf_safely(win, target_buf)
end

M.user_closed_by_sql = state.user_closed_by_sql

function M.is_user_closed(sql_path) return require("plugins.database.results").is_user_closed(sql_path) end

function M.set_user_closed(sql_path, closed)
  return require("plugins.database.results").set_user_closed(sql_path, closed)
end

---Build a credential-safe CLI process specification.
---@param db_url string|table
---@param opts? table
---@return table|nil
---@return string|nil
function M.build_process(db_url, opts)
  db_url = type(db_url) == "table" and (db_url.url or db_url[1] or "") or tostring(db_url)
  local adapter = adapters[M.get_adapter(db_url)]
  if not adapter then return nil, "Unsupported database adapter" end
  return adapter.build_process(db_url, opts)
end

return setmetatable(M, {
  __index = function(_, key)
    if key == "is_deleting_result" then return state.is_deleting_result end
  end,
  __newindex = function(_, key, value)
    if key == "is_deleting_result" then
      state.is_deleting_result = value
    else
      rawset(M, key, value)
    end
  end,
})
