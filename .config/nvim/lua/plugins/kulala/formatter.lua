-- lua/plugins/kulala/formatter.lua
-- Dedicated formatter for HTTP/REST and embedded GraphQL/JSON buffers.

local M = {}

local function format_json(text)
  local ok, decoded = pcall(vim.json.decode, text)
  if not ok then
    local fixed = text:gsub('(["%d%a%}%]])%s*\n(%s*")([%w_]+)"%s*:', '%1,\n%2%3":')
    ok, decoded = pcall(vim.json.decode, fixed)
    if not ok then return nil end
  end

  local function dump(val, indent)
    local t = type(val)
    if t == "table" then
      local is_array = vim.islist and vim.islist(val) or (#val > 0)
      if is_array then
        if #val == 0 then return "[]" end
        local parts = { "[" }
        for _, item in ipairs(val) do
          table.insert(parts, ("\n%s%s,"):format(indent .. "  ", dump(item, indent .. "  ")))
        end
        parts[#parts] = parts[#parts]:sub(1, -2)
        table.insert(parts, ("\n%s]"):format(indent))
        return table.concat(parts)
      else
        local keys = {}
        for k in pairs(val) do
          table.insert(keys, k)
        end
        table.sort(keys)
        if #keys == 0 then return "{}" end
        local parts = { "{" }
        for _, k in ipairs(keys) do
          table.insert(parts, ("\n%s%s: %s,"):format(indent .. "  ", vim.json.encode(k), dump(val[k], indent .. "  ")))
        end
        parts[#parts] = parts[#parts]:sub(1, -2)
        table.insert(parts, ("\n%s}"):format(indent))
        return table.concat(parts)
      end
    else
      return vim.json.encode(val)
    end
  end

  return dump(decoded, "")
end

local function format_graphql(lines_in)
  local out = {}
  local depth = 0
  for _, line in ipairs(lines_in) do
    local trimmed = vim.trim(line)
    if trimmed ~= "" then
      local closes = 0
      for _ in trimmed:gmatch("}") do
        closes = closes + 1
      end
      local opens = 0
      for _ in trimmed:gmatch("{") do
        opens = opens + 1
      end

      if trimmed:sub(1, 1) == "}" then depth = math.max(0, depth - 1) end

      local pad = string.rep("  ", depth)
      table.insert(out, pad .. trimmed)

      if trimmed:sub(1, 1) ~= "}" then depth = depth + (opens - closes) end
    end
  end
  return out
end

function M.format_lines(lines_in)
  local result = {}
  local in_body = false
  local body_lines = {}

  local function flush_body()
    if #body_lines == 0 then return end
    local full_body = table.concat(body_lines, "\n")
    local json_fmt = format_json(full_body)
    if json_fmt then
      for l in json_fmt:gmatch("[^\r\n]+") do
        table.insert(result, l)
      end
    else
      local gql_part = {}
      local json_part = {}
      local seen_json = false
      for _, l in ipairs(body_lines) do
        local tr = vim.trim(l)
        if tr:sub(1, 1) == "{" and not tr:find("query", 1, true) and not tr:find("mutation", 1, true) then
          seen_json = true
        end
        if seen_json then
          table.insert(json_part, l)
        else
          table.insert(gql_part, l)
        end
      end

      if #gql_part > 0 then
        local gql_formatted = format_graphql(gql_part)
        for _, l in ipairs(gql_formatted) do
          table.insert(result, l)
        end
      end

      if #json_part > 0 then
        local j_str = table.concat(json_part, "\n")
        local j_fmt = format_json(j_str)
        if j_fmt then
          if #result > 0 and result[#result] ~= "" then table.insert(result, "") end
          for l in j_fmt:gmatch("[^\r\n]+") do
            table.insert(result, l)
          end
        else
          for _, l in ipairs(json_part) do
            table.insert(result, l)
          end
        end
      end
    end
    body_lines = {}
  end

  for _, line in ipairs(lines_in) do
    local tr = vim.trim(line)
    if tr:sub(1, 3) == "###" then
      flush_body()
      in_body = false
      if #result > 0 and result[#result] ~= "" then table.insert(result, "") end
      table.insert(result, tr)
    elseif tr:match("^[A-Z]+%s+") then
      flush_body()
      in_body = false
      table.insert(result, tr)
    elseif tr == "" and not in_body then
      table.insert(result, "")
      in_body = true
    elseif in_body then
      table.insert(body_lines, line)
    else
      table.insert(result, tr)
    end
  end
  flush_body()

  return result
end

return M
