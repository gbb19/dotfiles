-- Cursor-aware SQL completion context. Positions are byte offsets, like Blink's cursor.
local M = {}

local keywords = {}
for word in (
  "SELECT FROM JOIN INTO UPDATE INSERT DELETE REPLACE SET WHERE HAVING ON USING RETURNING "
  .. "VALUES VALUE DEFAULT AS ONLY TABLE TRUNCATE ALTER DROP CREATE GROUP ORDER BY LIMIT OFFSET "
  .. "LEFT RIGHT INNER OUTER FULL CROSS NATURAL UNION EXCEPT INTERSECT AND OR NOT WITH "
  .. "CONFLICT DO NOTHING DUPLICATE KEY LOW_PRIORITY IGNORE DELAYED"
):gmatch("%S+") do
  keywords[word] = true
end

local function tokenize(text)
  local tokens, i, depth = {}, 1, 0
  while i <= #text do
    local start, char = i, text:sub(i, i)
    local kind, value = "symbol", char
    if char:match("%s") then
      i = i + 1
    elseif text:sub(i, i + 1) == "--" then
      i = text:find("\n", i + 2, true) or (#text + 1)
      kind = "comment"
    elseif text:sub(i, i + 1) == "/*" then
      local close = text:find("*/", i + 2, true)
      i = close and close + 2 or (#text + 1)
      kind = "comment"
    elseif char == "'" or char == '"' or char == "`" then
      i = i + 1
      while i <= #text do
        if text:sub(i, i) == char then
          i = i + 1
          if text:sub(i, i) ~= char then break end
        end
        i = i + 1
      end
      kind = char == "'" and "literal" or "identifier"
      value = text:sub(start + 1, i - 2):gsub(char .. char, char)
    elseif char == "$" and text:sub(i):match("^%$[%w_]*%$") then
      local tag = text:sub(i):match("^(%$[%w_]*%$)")
      local close = text:find(tag, i + #tag, true)
      i = close and close + #tag or (#text + 1)
      kind = "literal"
    elseif char:match("[%w_]") then
      i = i + 1
      while text:sub(i, i):match("[%w_$]") do i = i + 1 end
      value = text:sub(start, i - 1)
      kind = "word"
    else
      i = i + 1
    end
    if not char:match("%s") then
      if value == ")" and kind == "symbol" then depth = math.max(0, depth - 1) end
      tokens[#tokens + 1] = {
        value = value,
        raw = text:sub(start, i - 1),
        kind = kind,
        start = start,
        finish = i - 1,
        depth = depth,
        keyword = kind == "word" and keywords[value:upper()] and value:upper() or nil,
      }
      if value == "(" and kind == "symbol" then depth = depth + 1 end
    end
  end
  return tokens
end

local function identifier(token)
  return token and (token.kind == "identifier" or (token.kind == "word" and not token.keyword))
end

local function read_relation(tokens, index)
  if tokens[index] and tokens[index].keyword == "ONLY" then index = index + 1 end
  if not identifier(tokens[index]) then return nil end
  local first, name = index, tokens[index].raw
  while tokens[index + 1] and tokens[index + 1].value == "." and identifier(tokens[index + 2]) do
    name = name .. "." .. tokens[index + 2].raw
    index = index + 2
  end
  local name_end = tokens[index].finish
  if tokens[index + 1] and tokens[index + 1].keyword == "AS" then index = index + 1 end
  local alias
  if identifier(tokens[index + 1]) then
    alias = tokens[index + 1].value
    index = index + 1
  end
  return { name = name, alias = alias, start = tokens[first].start, name_end = name_end }, index
end

function M.parse(text, cursor)
  local all = tokenize(text)
  local first, last = 1, #all
  for i, token in ipairs(all) do
    if token.kind == "symbol" and token.value == ";" then
      if token.finish <= cursor then
        first = i + 1
      else
        last = i - 1
        break
      end
    end
  end

  -- Choose the innermost query containing the cursor; ordinary function/list
  -- parentheses stay in their surrounding query's scope.
  local depth, scope_start, scope_end = 0, first, last
  for i = first, last do
    local token = all[i]
    if token.start > cursor then break end
    if
      token.keyword == "SELECT" or token.keyword == "INSERT"
      or token.keyword == "UPDATE" or token.keyword == "DELETE"
    then
      if token.depth > depth then
        local ending = last
        for j = i + 1, last do
          if all[j].depth < token.depth then
            ending = j - 1
            break
          end
        end
        if ending == last or cursor <= all[ending + 1].start then
          depth, scope_start, scope_end = token.depth, i, ending
        end
      end
    end
  end

  local tokens, prefix = {}, {}
  for i = scope_start, scope_end do
    local token = all[i]
    if token.kind ~= "comment" then
      tokens[#tokens + 1] = token
      if token.finish <= cursor then prefix[#prefix + 1] = token end
    end
    if
      token.start <= cursor and cursor <= token.finish
      and (token.kind == "comment" or token.kind == "literal")
    then
      return { kind = "none", tables = {} }
    end
  end

  local relations, target, command, table_list = {}, nil, nil, false
  for i, token in ipairs(tokens) do
    if token.depth == depth then
      local kw = token.keyword
      if not command and (kw == "SELECT" or kw == "INSERT" or kw == "UPDATE" or kw == "DELETE" or kw == "REPLACE") then
        command = kw
      end
      local previous = tokens[i - 1] and tokens[i - 1].keyword
      local is_target = (kw == "INTO" and (command == "INSERT" or command == "REPLACE"))
        or (kw == "UPDATE" and command == "UPDATE" and previous ~= "DO" and previous ~= "KEY")
      local intro = is_target or kw == "FROM" or kw == "JOIN" or (kw == "USING" and command == "DELETE")
      if intro or (table_list and token.value == ",") then
        local relation = read_relation(tokens, i + 1)
        if relation then
          relations[#relations + 1] = relation
          if is_target or (command == "DELETE" and kw == "FROM" and not target) then target = relation end
        end
        table_list = true
      elseif kw and kw ~= "AS" and kw ~= "ONLY" then
        table_list = false
      end
    end
  end

  local kind, clause, insert_select = "keyword", nil, false
  local current = prefix[#prefix]
  local partial = current and current.finish == cursor and identifier(current)
  for i, token in ipairs(prefix) do
    if token.depth == depth and not (partial and i == #prefix) then
      local kw = token.keyword
      if kw == "SELECT" and (command == "INSERT" or command == "REPLACE") then insert_select = true end
      if kw == "CONFLICT" or kw == "DUPLICATE" then insert_select = false end
      if kw == "UPDATE" and prefix[i - 1] and prefix[i - 1].keyword == "KEY" and command == "INSERT" then
        kind, clause = "column", "SET"
      elseif kw == "FROM" or kw == "JOIN" or kw == "INTO" or kw == "TABLE" or kw == "TRUNCATE"
        or (kw == "USING" and command == "DELETE") or (kw == "UPDATE" and command == "UPDATE") then
        kind, clause = "table", kw
      elseif kw == "SELECT" or kw == "SET" or kw == "WHERE" or kw == "HAVING" or kw == "ON"
        or kw == "BY" or kw == "RETURNING" then
        kind, clause = "column", kw
      elseif kw == "VALUES" or kw == "VALUE" or kw == "LIMIT" or kw == "OFFSET" or kw == "CONFLICT" then
        kind, clause = "keyword", kw
      elseif kind == "table" and identifier(token) then
        local next_token = prefix[i + 1]
        if not next_token or next_token.value ~= "." then kind = "keyword" end
      elseif token.value == "," and (clause == "FROM" or clause == "USING") then
        kind = "table"
      end
    end
  end
  if target and (command == "INSERT" or command == "REPLACE") then
    local opening
    for _, token in ipairs(prefix) do
      if token.value == "(" and token.depth == depth and token.start > target.name_end
        and (clause == "INTO" or clause == "CONFLICT") then opening = token end
      if token.value == ")" and token.depth == depth then opening = nil end
    end
    if opening then kind, clause = "column", "insert_columns" end
  end

  local dot_index = partial and (#prefix - 1) or #prefix
  local qualifier
  if prefix[dot_index] and prefix[dot_index].value == "." and identifier(prefix[dot_index - 1]) then
    qualifier = prefix[dot_index - 1].value
    if kind ~= "table" then kind = "column" end
  end
  local tables, seen = {}, {}
  for _, relation in ipairs(relations) do
    local _, short_name = require("plugins.database.sql").split_table_name(relation.name)
    local matches = (not qualifier or qualifier == relation.alias or qualifier == short_name)
      and not (insert_select and relation == target and clause ~= "RETURNING" and not qualifier)
    local target_columns = clause == "SET" or clause == "insert_columns" or clause == "RETURNING"
    if matches and (not target or not target_columns or relation == target or qualifier) then
      if not seen[relation.name] then
        tables[#tables + 1] = relation.name
        seen[relation.name] = true
      end
    end
  end
  if qualifier and qualifier:lower() == "excluded" and target and command == "INSERT" then
    tables = { target.name }
  end
  if qualifier and #tables == 0 and kind == "column" then tables[1] = qualifier end
  return { kind = kind, tables = tables, qualifier = qualifier, relations = relations, target = target }
end

local cached
function M.for_buffer(bufnr, row, col, line)
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  if
    cached and cached.bufnr == bufnr and cached.tick == tick and cached.row == row
    and cached.col == col and cached.line == line
  then
    return cached.result
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if line then lines[row] = line end
  local cursor = col
  for i = 1, row - 1 do cursor = cursor + #lines[i] + 1 end
  local result = M.parse(table.concat(lines, "\n"), cursor)
  cached = { bufnr = bufnr, tick = tick, row = row, col = col, line = line, result = result }
  return result
end

return M
