-- Delimited text parsing/encoding for CLI machine-readable output.

local M = {}

---@param text string
---@return string[][]
function M.parse_csv(text)
  local rows, row, field = {}, {}, {}
  local quoted = false
  local index = 1
  while index <= #text do
    local char = text:sub(index, index)
    if quoted then
      if char == '"' and text:sub(index + 1, index + 1) == '"' then
        field[#field + 1] = '"'
        index = index + 1
      elseif char == '"' then
        quoted = false
      else
        field[#field + 1] = char
      end
    elseif char == '"' and #field == 0 then
      quoted = true
    elseif char == "," then
      row[#row + 1] = table.concat(field)
      field = {}
    elseif char == "\n" then
      row[#row + 1] = table.concat(field):gsub("\r$", "")
      rows[#rows + 1] = row
      row, field = {}, {}
    else
      field[#field + 1] = char
    end
    index = index + 1
  end
  if #field > 0 or #row > 0 then
    row[#row + 1] = table.concat(field):gsub("\r$", "")
    rows[#rows + 1] = row
  end
  return rows
end

local function mysql_unescape(value)
  return (
    value:gsub("\\([0btnrZ\\])", {
      ["0"] = "\0",
      b = "\b",
      t = "\t",
      n = "\n",
      r = "\r",
      Z = string.char(26),
      ["\\"] = "\\",
    })
  )
end

---@param text string
---@return string[][]
function M.parse_mysql_tsv(text)
  local rows = {}
  local lines = vim.split(text or "", "\n", { plain = true })
  if lines[#lines] == "" then table.remove(lines) end
  for _, line in ipairs(lines) do
    line = line:gsub("\r$", "")
    local row = {}
    local start = 1
    while true do
      local tab = line:find("\t", start, true)
      if not tab then
        row[#row + 1] = mysql_unescape(line:sub(start))
        break
      end
      row[#row + 1] = mysql_unescape(line:sub(start, tab - 1))
      start = tab + 1
    end
    rows[#rows + 1] = row
  end
  return rows
end

local function csv_field(value)
  value = tostring(value or "")
  if value:find('[,"\r\n]') then return '"' .. value:gsub('"', '""') .. '"' end
  return value
end

---@param rows string[][]
---@return string
function M.to_csv(rows)
  local lines = {}
  for _, row in ipairs(rows) do
    local fields = {}
    for index, value in ipairs(row) do
      fields[index] = csv_field(value)
    end
    lines[#lines + 1] = table.concat(fields, ",")
  end
  return table.concat(lines, "\n")
end

local function compact_json_text(value)
  local output = {}
  local quoted, escaped = false, false
  for index = 1, #value do
    local char = value:sub(index, index)
    if quoted then
      output[#output + 1] = char
      if escaped then
        escaped = false
      elseif char == "\\" then
        escaped = true
      elseif char == '"' then
        quoted = false
      end
    elseif char == '"' then
      quoted = true
      output[#output + 1] = char
    elseif not char:match("%s") then
      output[#output + 1] = char
    end
  end
  return table.concat(output)
end

---@param value any
---@return string
function M.pretty_json(value)
  local compact
  if type(value) == "string" then
    vim.json.decode(value) -- validate before formatting
    compact = compact_json_text(value)
  else
    compact = vim.json.encode(value)
  end

  local output = {}
  local indent = 0
  local quoted, escaped = false, false
  local index = 1
  while index <= #compact do
    local char = compact:sub(index, index)
    local next_char = compact:sub(index + 1, index + 1)
    if quoted then
      output[#output + 1] = char
      if escaped then
        escaped = false
      elseif char == "\\" then
        escaped = true
      elseif char == '"' then
        quoted = false
      end
    elseif char == '"' then
      quoted = true
      output[#output + 1] = char
    elseif (char == "{" and next_char == "}") or (char == "[" and next_char == "]") then
      output[#output + 1] = char .. next_char
      index = index + 1
    elseif char == "{" or char == "[" then
      indent = indent + 1
      output[#output + 1] = char .. "\n" .. string.rep("  ", indent)
    elseif char == "}" or char == "]" then
      indent = indent - 1
      output[#output + 1] = "\n" .. string.rep("  ", indent) .. char
    elseif char == "," then
      output[#output + 1] = ",\n" .. string.rep("  ", indent)
    elseif char == ":" then
      output[#output + 1] = ": "
    else
      output[#output + 1] = char
    end
    index = index + 1
  end
  return table.concat(output)
end

local function json_cell(value)
  value = tostring(value or "")
  local candidate = vim.trim(value)
  local first, last = candidate:sub(1, 1), candidate:sub(-1, -1)
  if (first == "{" and last == "}") or (first == "[" and last == "]") then
    local valid = pcall(vim.json.decode, candidate)
    if valid then return compact_json_text(candidate) end
  end
  return vim.json.encode(value)
end

---@param rows string[][]
---@return string
function M.to_json(rows)
  local header = rows[1] or {}
  local objects = {}
  for row_index = 2, #rows do
    local fields = {}
    for column_index, name in ipairs(header) do
      fields[#fields + 1] = vim.json.encode(tostring(name)) .. ":" .. json_cell(rows[row_index][column_index])
    end
    objects[#objects + 1] = "{" .. table.concat(fields, ",") .. "}"
  end
  return M.pretty_json("[" .. table.concat(objects, ",") .. "]")
end

return M
