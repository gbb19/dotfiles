-- PostgreSQL CLI adapter.

local M = {
  name = "postgres",
  quote_char = '"',
}

local credentials = require("plugins.database.credentials")
local delimited = require("plugins.database.delimited")
local uri = require("plugins.database.uri")

local function quote_literal(value) return "'" .. tostring(value or ""):gsub("'", "''") .. "'" end

local function split_table_name(table_name) return require("plugins.database.sql").split_table_name(table_name) end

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
SELECT
    n.nspname AS table_schema,
    r.relname AS table_name,
    CASE WHEN pg_catalog.has_schema_privilege(n.oid, 'USAGE')
          AND (
              pg_catalog.has_table_privilege(r.oid, 'SELECT')
              OR pg_catalog.has_any_column_privilege(r.oid, 'SELECT')
          )
         THEN 'yes' ELSE 'no' END AS can_select
FROM pg_catalog.pg_class r
JOIN pg_catalog.pg_namespace n ON n.oid = r.relnamespace
WHERE r.relkind IN ('r', 'p', 'v', 'm', 'f')
  AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'pgagent')
  AND n.nspname NOT LIKE '\_timescaledb\_%' ESCAPE '\'
  AND n.nspname NOT LIKE 'timescaledb\_%' ESCAPE '\'
  AND lower(r.relname) NOT LIKE '%columnstore%'
  AND lower(r.relname) NOT LIKE '%compressed%'
  AND r.relname NOT LIKE '\_hyper\_%\_chunk' ESCAPE '\'
  AND NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_inherits i WHERE i.inhrelid = r.oid
  )
ORDER BY n.nspname, r.relname;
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
    if row[2] and row[2] ~= "" then
      tables[#tables + 1] = { schema = row[1], name = row[2], can_select = row[3] ~= "no" }
    end
  end
  return tables
end

function M.build_metadata(db_url)
  local query = [[
WITH eligible_relations AS MATERIALIZED (
    SELECT n.nspname AS table_schema, r.relname AS table_name, r.oid
    FROM pg_catalog.pg_class r
    JOIN pg_catalog.pg_namespace n ON n.oid = r.relnamespace
    WHERE r.relkind IN ('r', 'p', 'v', 'm', 'f')
      AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'pgagent')
      AND n.nspname NOT LIKE '\_timescaledb\_%' ESCAPE '\'
      AND n.nspname NOT LIKE 'timescaledb\_%' ESCAPE '\'
      AND lower(r.relname) NOT LIKE '%columnstore%'
      AND lower(r.relname) NOT LIKE '%compressed%'
      AND r.relname NOT LIKE '\_hyper\_%\_chunk' ESCAPE '\'
      AND NOT EXISTS (
          SELECT 1 FROM pg_catalog.pg_inherits i WHERE i.inhrelid = r.oid
      )
      AND (
          pg_catalog.has_table_privilege(r.oid, 'SELECT')
          OR pg_catalog.has_any_column_privilege(r.oid, 'SELECT')
      )
)
SELECT
    r.table_schema,
    r.table_name,
    a.attname AS column_name,
    pg_catalog.format_type(a.atttypid, a.atttypmod) AS type,
    CASE WHEN a.attnotnull THEN 'NO' ELSE 'YES' END AS is_nullable,
    coalesce(pg_catalog.col_description(r.oid, a.attnum), '') AS description
FROM eligible_relations r
LEFT JOIN pg_catalog.pg_attribute a
       ON a.attrelid = r.oid
      AND a.attnum > 0
      AND NOT a.attisdropped
ORDER BY r.table_schema, r.table_name, a.attnum;
]]
  local spec, err = M.build_process(db_url, { format = "csv", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_metadata, err
end

function M.parse_metadata(stdout)
  local data = delimited.parse_csv(stdout)
  local metadata = { tables = {}, columns = {} }
  local seen_tables = {}
  for index = 2, #data do
    local row = data[index]
    local schema, tbl = row[1], row[2]
    if tbl and tbl ~= "" then
      local key = tostring(schema or "") .. "\0" .. tbl
      if not seen_tables[key] then
        seen_tables[key] = true
        metadata.tables[#metadata.tables + 1] = { schema = schema, name = tbl }
      end
      if row[3] and row[3] ~= "" then
        local detail = row[4] or ""
        if row[5] == "YES" then detail = detail .. " | nullable" end
        metadata.columns[#metadata.columns + 1] = {
          schema = schema,
          table = tbl,
          col = row[3],
          detail = detail,
          desc = row[6] or "",
        }
      end
    end
  end
  return metadata
end

return M
