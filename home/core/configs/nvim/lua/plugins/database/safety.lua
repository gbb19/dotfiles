-- Central safety policy for database execution.

local M = {}

local function connection_text(bufnr, db_url)
  local safe_url = require("plugins.database.uri").without_password(tostring(db_url or ""))
  local values = { safe_url }
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    values[#values + 1] = tostring(vim.b[bufnr].db_profile or "")
    values[#values + 1] = tostring(vim.b[bufnr].db_service or "")
  end
  return table.concat(values, " "):lower()
end

---@param bufnr integer|nil
---@param db_url string|table
---@return boolean
function M.is_production(bufnr, db_url)
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] or "" end
  local text = connection_text(bufnr, db_url)
  return text:match("%f[%a]production%f[%A]") ~= nil or text:match("%f[%a]prod%f[%A]") ~= nil
end

---@param bufnr integer|nil
---@param db_url string|table
---@param action string
---@param callback function
function M.confirm(bufnr, db_url, action, callback)
  if not M.is_production(bufnr, db_url) then return callback() end

  vim.ui.input({
    prompt = ("WARNING: Production DB! Confirm '%s' by typing 'yes': "):format(action),
  }, function(input)
    if input and input:lower() == "yes" then
      callback()
    else
      require("core.notify").notify("db_operation_cancelled")
    end
  end)
end

local write_keywords = {
  alter = true,
  call = true,
  cluster = true,
  comment = true,
  copy = true,
  create = true,
  delete = true,
  ["do"] = true,
  drop = true,
  execute = true,
  grant = true,
  insert = true,
  lock = true,
  merge = true,
  refresh = true,
  reindex = true,
  replace = true,
  revoke = true,
  truncate = true,
  update = true,
  vacuum = true,
}

local read_starts = {
  describe = true,
  desc = true,
  pragma = true,
  select = true,
  show = true,
  table = true,
  values = true,
  with = true,
}

local function scrub_sql(text)
  local output = {}
  local index = 1
  local state = "normal"
  while index <= #text do
    local char = text:sub(index, index)
    local next_char = text:sub(index + 1, index + 1)
    if state == "line_comment" then
      if char == "\n" then
        state = "normal"
        output[#output + 1] = " "
      end
    elseif state == "block_comment" then
      if char == "*" and next_char == "/" then
        state = "normal"
        index = index + 1
      end
    elseif state == "single" then
      if char == "'" and next_char == "'" then
        index = index + 1
      elseif char == "'" then
        state = "normal"
      end
    elseif state == "double" then
      if char == '"' and next_char == '"' then
        index = index + 1
      elseif char == '"' then
        state = "normal"
      end
    elseif state == "backtick" then
      if char == "`" and next_char == "`" then
        index = index + 1
      elseif char == "`" then
        state = "normal"
      end
    elseif char == "-" and next_char == "-" then
      state = "line_comment"
      index = index + 1
    elseif char == "/" and next_char == "*" then
      state = "block_comment"
      index = index + 1
    elseif char == "'" then
      state = "single"
      output[#output + 1] = " "
    elseif char == '"' then
      state = "double"
      output[#output + 1] = " "
    elseif char == "`" then
      state = "backtick"
      output[#output + 1] = " "
    else
      output[#output + 1] = char
    end
    index = index + 1
  end
  return table.concat(output):lower()
end

---Conservatively allow EXPLAIN ANALYZE only for read-oriented statements.
---@param query string
---@return boolean
function M.is_explain_safe(query)
  local scrubbed = scrub_sql(query)
  local first = scrubbed:match("^%s*([%a_]+)")
  if not first or not read_starts[first] then return false end
  for word in scrubbed:gmatch("[%a_]+") do
    if write_keywords[word] then return false end
  end
  return true
end

return M
