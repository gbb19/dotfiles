-- SQLite CLI adapter.

local M = {
  name = "sqlite",
  quote_char = '"',
}

local delimited = require("plugins.database.delimited")
local uri = require("plugins.database.uri")

local function quote_literal(value) return "'" .. tostring(value or ""):gsub("'", "''") .. "'" end

local function split_table_name(table_name) return require("plugins.database.sql").split_table_name(table_name) end

---@param db_url string
---@param opts? { format?: "table"|"csv" }
---@return table|nil
---@return string|nil
function M.build_process(db_url, opts)
  opts = opts or {}
  local path = uri.sqlite_path(db_url)
  if not path or path == "" then return nil, "Invalid SQLite connection URI" end
  local cmd = { "sqlite3", "-bail" }
  if opts.format == "csv" then
    vim.list_extend(cmd, { "-csv", "-header" })
  else
    vim.list_extend(cmd, { "-header", "-column" })
  end
  cmd[#cmd + 1] = path
  return { cmd = cmd, db_url = db_url }
end

function M.build_column(db_url, table_name)
  local _, tbl = split_table_name(table_name)
  local query = "SELECT name, type, CASE \"notnull\" WHEN 1 THEN 'NO' ELSE 'YES' END, '' "
    .. "FROM pragma_table_info("
    .. quote_literal(tbl)
    .. ");"
  local spec, err = M.build_process(db_url, { format = "csv" })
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
  local query = "SELECT 'main' AS table_schema, name AS table_name "
    .. "FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name;"
  local spec, err = M.build_process(db_url, { format = "csv" })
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
