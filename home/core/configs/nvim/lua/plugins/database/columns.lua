-- Database-aware SQL column completion.
-- Custom blink.cmp source for SQL column autocomplete.
--
-- Rationale:
-- The custom source resolves schema-qualified aliases and lazy-loads columns
-- through the same CLI adapters as query execution.
--
-- Supported databases: PostgreSQL, MySQL / MariaDB, SQLite  (via shared)

local shared = require("plugins.database.shared")

-- Cache: keyed by "db_url|table_name" -> { items, timestamp }
local _cache = {}
local CACHE_TTL = 300 -- seconds
local _request_generations = {}

local function next_request(bufnr)
  local generation = (_request_generations[bufnr] or 0) + 1
  _request_generations[bufnr] = generation
  return generation
end

local function connection_generation(bufnr) return tonumber(vim.b[bufnr].db_connection_generation) or 0 end

local function current_url(bufnr)
  local value = vim.b[bufnr].db or vim.g.db
  if type(value) == "table" then value = value.url or value[1] end
  return type(value) == "string" and value or nil
end

local function request_is_current(bufnr, db_url, connection_id, request_id)
  return vim.api.nvim_buf_is_valid(bufnr)
    and current_url(bufnr) == db_url
    and connection_generation(bufnr) == connection_id
    and _request_generations[bufnr] == request_id
end

-- ---------------------------------------------------------------------------
-- blink.cmp source implementation
-- ---------------------------------------------------------------------------

local SqlColumnSource = {}
SqlColumnSource.__index = SqlColumnSource

function SqlColumnSource.new() return setmetatable({}, SqlColumnSource) end

-- Note: enabled() is intentionally omitted.
-- SQL-filetype scoping is handled by per_filetype in lsp.lua to avoid
-- timing races where vim.bo.filetype may not be set at InsertEnter.

function SqlColumnSource:get_trigger_characters() return { "." } end

function SqlColumnSource:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    callback(nil)
    return
  end
  local request_id = next_request(bufnr)
  local connection_id = connection_generation(bufnr)
  local db_url = current_url(bufnr)
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] end
  if not db_url or db_url == "" then
    callback(nil)
    return
  end

  -- Only proceed if we know the adapter
  if not shared.get_adapter(db_url) then
    callback(nil)
    return
  end

  -- Detect "alias." or "alias.partial" in the line up to the cursor.
  -- ctx.cursor[2] is 0-indexed column index, so sub(1, col) gets all characters before the cursor.
  local line_before = ctx.line:sub(1, ctx.cursor[2])
  local raw_alias = line_before:match('([%w_"]+)%.[%w_]*$')
  if not raw_alias then
    callback(nil)
    return
  end
  local alias = raw_alias:gsub('^"', ""):gsub('"$', "")

  -- Resolve alias -> full table name (e.g. "sp" -> "warehousing.spare_part_inventory_aggregate")
  local table_name = shared.resolve_alias_in_buf(bufnr, alias)

  -- Check cache (keyed per db_url+table to prevent cross-database collisions)
  local cache_key = db_url .. "|" .. table_name
  local cached = _cache[cache_key]
  if cached and (os.time() - cached.ts) < CACHE_TTL then
    if not request_is_current(bufnr, db_url, connection_id, request_id) then return end
    callback({
      is_incomplete_forward = false,
      is_incomplete_backward = false,
      items = cached.items,
    })
    return
  end

  -- Get database adapter for quoting settings
  local adapter = shared.get_adapter(db_url)

  -- Fetch columns asynchronously via the shared utility
  shared.fetch_columns_async(db_url, table_name, bufnr, function(rows)
    if not request_is_current(bufnr, db_url, connection_id, request_id) then return end
    if not rows or #rows == 0 then
      callback(nil)
      return
    end

    local items = shared.rows_to_completion_items(rows, adapter)
    _cache[cache_key] = { items = items, ts = os.time() }

    callback({
      is_incomplete_forward = false,
      is_incomplete_backward = false,
      items = items,
    })
  end)
end

-- Utility: clear the column cache (e.g. after schema migrations)
function SqlColumnSource.clear_cache()
  _cache = {}
  require("core.notify").notify("db_cache_cleared")
end

function SqlColumnSource.prime_cache(db_url, rows)
  if type(db_url) ~= "string" or db_url == "" or type(rows) ~= "table" then return end
  local adapter = shared.get_adapter(db_url)
  local default_schema
  if adapter == "mysql" then
    local parsed = require("plugins.database.uri").parse(db_url)
    default_schema = parsed and parsed.path or nil
  end
  local grouped = {}

  for _, row in ipairs(rows) do
    if row.table and row.table ~= "" and row.col and row.col ~= "" then
      local qualified = row.schema and row.schema ~= "" and (row.schema .. "." .. row.table) or row.table
      grouped[qualified] = grouped[qualified] or {}
      grouped[qualified][#grouped[qualified] + 1] = row

      if row.schema == "public" or row.schema == "main" or row.schema == default_schema then
        grouped[row.table] = grouped[row.table] or {}
        grouped[row.table][#grouped[row.table] + 1] = row
      end
    end
  end

  local now = os.time()
  for table_name, table_rows in pairs(grouped) do
    _cache[db_url .. "|" .. table_name] = {
      items = shared.rows_to_completion_items(table_rows, adapter),
      ts = now,
    }
  end
end

-- blink.cmp expects the module itself to be the source class (calls source.new())
SqlColumnSource._test = {
  request_is_current = request_is_current,
  next_request = next_request,
}

return SqlColumnSource
