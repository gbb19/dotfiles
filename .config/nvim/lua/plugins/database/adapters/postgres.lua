-- PostgreSQL CLI adapter.

local M = {
  name = "postgres",
  quote_char = '"',
}

local credentials = require("plugins.database.credentials")
local delimited = require("plugins.database.delimited")
local uri = require("plugins.database.uri")

local function quote_literal(value)
  return "'" .. tostring(value or ""):gsub("'", "''") .. "'"
end

local function split_table_name(table_name)
  return require("plugins.database.sql").split_table_name(table_name)
end

---@param db_url string
---@param opts? { format?: "table"|"csv", connect_timeout?: integer }
---@return table|nil
---@return string|nil
function M.build_process(db_url, opts)
  opts = opts or {}
  local sanitized, password = uri.without_password(db_url)
  local cleanup
  local env = {}
  if password ~= nil then
    local path, remove, credential_error = credentials.postgres_passfile(password)
    if not path then return nil, credential_error end
    env.PGPASSFILE = path
    cleanup = remove
  end
  if opts.connect_timeout then env.PGCONNECT_TIMEOUT = tostring(opts.connect_timeout) end

  local cmd = { "psql", "-X", "-v", "ON_ERROR_STOP=1" }
  if opts.format == "csv" then cmd[#cmd + 1] = "--csv" end
  cmd[#cmd + 1] = sanitized
  return {
    cmd = cmd,
    env = next(env) and env or nil,
    cleanup = cleanup,
    db_url = db_url,
  }
end

function M.build_column(db_url, table_name)
  local schema, tbl = split_table_name(table_name)
  local schema_clause = schema and ("AND c.table_schema = " .. quote_literal(schema)) or ""
  local query = ([[
SELECT
    c.column_name,
    CASE
        WHEN c.data_type = 'character varying' THEN 'varchar(' || c.character_maximum_length || ')'
        WHEN c.data_type = 'numeric'           THEN 'numeric(' || c.numeric_precision || ',' || c.numeric_scale || ')'
        ELSE c.data_type
    END AS type,
    c.is_nullable,
    coalesce(pg_catalog.col_description(pg_c.oid, c.ordinal_position), '') AS description
FROM information_schema.columns c
JOIN pg_catalog.pg_class     pg_c ON pg_c.relname = c.table_name
JOIN pg_catalog.pg_namespace pg_n ON pg_n.oid = pg_c.relnamespace
                                  AND pg_n.nspname = c.table_schema
WHERE c.table_name = %s %s
ORDER BY c.ordinal_position;
  ]]):format(quote_literal(tbl), schema_clause)

  local spec, err = M.build_process(db_url, { format = "csv", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_columns, err
end

function M.parse_columns(stdout)
  local data = delimited.parse_csv(stdout)
  local rows = {}
  for index = 2, #data do
    local row = data[index]
    if row[1] and row[1] ~= "" then
      local detail = row[2] or ""
      if row[3] == "YES" then detail = detail .. " | nullable" end
      rows[#rows + 1] = { col = row[1], detail = detail, desc = row[4] or "" }
    end
  end
  return rows
end

function M.build_tables(db_url)
  local query = [[
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema NOT IN (
    'pg_catalog', 'information_schema', 'pgagent',
    '_timescaledb_internal', '_timescaledb_cache',
    '_timescaledb_config', '_timescaledb_catalog',
    'timescaledb_experimental', 'timescaledb_information'
)
AND table_name NOT LIKE '_timescaledb_%'
AND table_name NOT LIKE '%_columnstore%'
AND table_name NOT LIKE '%_compressed%'
ORDER BY table_schema, table_name;
]]
  local spec, err = M.build_process(db_url, { format = "csv", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_tables, err
end

function M.parse_tables(stdout)
  local data = delimited.parse_csv(stdout)
  local tables = {}
  for index = 2, #data do
    local row = data[index]
    if row[2] and row[2] ~= "" then tables[#tables + 1] = { schema = row[1], name = row[2] } end
  end
  return tables
end

return M
