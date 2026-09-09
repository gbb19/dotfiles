-- MySQL / MariaDB CLI adapter.

local M = {
  name = "mysql",
  quote_char = "`",
}

local credentials = require("plugins.database.credentials")
local delimited = require("plugins.database.delimited")
local uri = require("plugins.database.uri")

local function quote_literal(value) return "'" .. tostring(value or ""):gsub("\\", "\\\\"):gsub("'", "''") .. "'" end

local function split_table_name(table_name) return require("plugins.database.sql").split_table_name(table_name) end

local allowed_query_options = {
  ["ssl-mode"] = "--ssl-mode=",
  ["ssl-ca"] = "--ssl-ca=",
  ["ssl-cert"] = "--ssl-cert=",
  ["ssl-key"] = "--ssl-key=",
  protocol = "--protocol=",
  socket = "--socket=",
}

---@param db_url string
---@param opts? { format?: "table"|"machine", connect_timeout?: integer }
---@return table|nil
---@return string|nil
function M.build_process(db_url, opts)
  opts = opts or {}
  local parsed = uri.parse(db_url)
  if not parsed or (parsed.scheme ~= "mysql" and parsed.scheme ~= "mariadb") then
    return nil, "Invalid MySQL connection URI"
  end

  local cmd = { "mysql" }
  local cleanup
  if parsed.raw_password ~= nil then
    local path, remove, credential_error = credentials.mysql_option_file(parsed.password or "")
    if not path then return nil, credential_error end
    cmd[#cmd + 1] = "--defaults-extra-file=" .. path
    cleanup = remove
  end
  if parsed.user and parsed.user ~= "" then cmd[#cmd + 1] = "--user=" .. parsed.user end
  if parsed.host and parsed.host ~= "" then cmd[#cmd + 1] = "--host=" .. parsed.host end
  if parsed.port then cmd[#cmd + 1] = "--port=" .. parsed.port end
  if parsed.path and parsed.path ~= "" then cmd[#cmd + 1] = "--database=" .. parsed.path end
  if opts.connect_timeout then cmd[#cmd + 1] = "--connect-timeout=" .. tostring(opts.connect_timeout) end
  for key, prefix in pairs(allowed_query_options) do
    if parsed.query[key] and parsed.query[key] ~= "" then cmd[#cmd + 1] = prefix .. parsed.query[key] end
  end
  cmd[#cmd + 1] = "--batch"
  if opts.format == "table" then cmd[#cmd + 1] = "--table" end

  return { cmd = cmd, cleanup = cleanup, db_url = db_url }
end

function M.build_column(db_url, table_name)
  local schema, tbl = split_table_name(table_name)
  local parsed = uri.parse(db_url) or {}
  local schema_name = schema or parsed.path
  local schema_clause = schema_name and schema_name ~= "" and ("AND TABLE_SCHEMA = " .. quote_literal(schema_name))
    or ""
  local query = "SELECT COLUMN_NAME, COLUMN_TYPE, IS_NULLABLE, COLUMN_COMMENT "
    .. "FROM INFORMATION_SCHEMA.COLUMNS "
    .. "WHERE TABLE_NAME = "
    .. quote_literal(tbl)
    .. " "
    .. schema_clause
    .. " ORDER BY ORDINAL_POSITION;"

  local spec, err = M.build_process(db_url, { format = "machine", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_columns, err
end

function M.parse_columns(stdout)
  local data = delimited.parse_mysql_tsv(stdout)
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
  local query = "SELECT TABLE_SCHEMA, TABLE_NAME FROM INFORMATION_SCHEMA.TABLES "
    .. "WHERE TABLE_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys') "
    .. "ORDER BY TABLE_SCHEMA, TABLE_NAME;"
  local spec, err = M.build_process(db_url, { format = "machine", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_tables, err
end

function M.parse_tables(stdout)
  local data = delimited.parse_mysql_tsv(stdout)
  local tables = {}
  for index = 2, #data do
    local row = data[index]
    if row[2] and row[2] ~= "" then tables[#tables + 1] = { schema = row[1], name = row[2] } end
  end
  return tables
end

function M.build_metadata(db_url)
  local query = "SELECT t.TABLE_SCHEMA, t.TABLE_NAME, c.COLUMN_NAME, c.COLUMN_TYPE, c.IS_NULLABLE, c.COLUMN_COMMENT "
    .. "FROM INFORMATION_SCHEMA.TABLES t "
    .. "LEFT JOIN INFORMATION_SCHEMA.COLUMNS c "
    .. "ON c.TABLE_SCHEMA = t.TABLE_SCHEMA AND c.TABLE_NAME = t.TABLE_NAME "
    .. "WHERE t.TABLE_SCHEMA NOT IN ('information_schema', 'mysql', 'performance_schema', 'sys') "
    .. "ORDER BY t.TABLE_SCHEMA, t.TABLE_NAME, c.ORDINAL_POSITION;"
  local spec, err = M.build_process(db_url, { format = "machine", connect_timeout = 3 })
  if spec then spec.stdin = query end
  return spec, M.parse_metadata, err
end

function M.parse_metadata(stdout)
  local data = delimited.parse_mysql_tsv(stdout)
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
