-- lua/plugins/hurl/graphql/schema.lua
-- GraphQL Schema parser, type inspection, and query template generator.

local M = {}

local function is_nil(val)
  return val == nil or val == vim.NIL
end

---Format a GraphQL type node into standard SDL notation (e.g. [Character!]!).
---@param type_node table|nil
---@return string
function M.format_type(type_node)
  if is_nil(type_node) or type(type_node) ~= "table" then return "Any" end
  if type_node.kind == "NON_NULL" then
    return M.format_type(type_node.ofType) .. "!"
  elseif type_node.kind == "LIST" then
    return "[" .. M.format_type(type_node.ofType) .. "]"
  else
    return (not is_nil(type_node.name) and type_node.name) or "Any"
  end
end

---Unwrap NON_NULL and LIST modifiers to get the core named type.
---@param type_node table|nil
---@return string|nil
function M.unwrap_type_name(type_node)
  if is_nil(type_node) or type(type_node) ~= "table" then return nil end
  if not is_nil(type_node.name) and type(type_node.name) == "string" then return type_node.name end
  if not is_nil(type_node.ofType) then return M.unwrap_type_name(type_node.ofType) end
  return nil
end

---Format arguments list into display string: (id: ID!, page: Int = 1)
---@param args table[]|nil
---@return string
function M.format_args(args)
  if is_nil(args) or type(args) ~= "table" or #args == 0 then return "" end
  local parts = {}
  for _, arg in ipairs(args) do
    local def = (not is_nil(arg.defaultValue)) and (" = " .. tostring(arg.defaultValue)) or ""
    parts[#parts + 1] = arg.name .. ": " .. M.format_type(arg.type) .. def
  end
  return "(" .. table.concat(parts, ", ") .. ")"
end

---Parse raw GraphQL introspection schema into structured catalog.
---@param raw table|string
---@return table|nil parsed_schema
function M.parse(raw)
  local data = raw
  if type(raw) == "string" then
    local ok, decoded = pcall(vim.json.decode, raw)
    if not ok or not decoded then return nil end
    data = decoded
  end

  local schema_root = data and data.data and data.data.__schema or data.__schema or data
  if not schema_root or is_nil(schema_root.types) or type(schema_root.types) ~= "table" then return nil end

  local types_map = {}
  for _, t in ipairs(schema_root.types) do
    if not is_nil(t.name) and type(t.name) == "string" then
      types_map[t.name] = t
    end
  end

  local queries = {}
  local mutations = {}

  local query_type_name = (not is_nil(schema_root.queryType) and type(schema_root.queryType) == "table" and schema_root.queryType.name) or "Query"
  local query_obj = types_map[query_type_name]
  if query_obj and not is_nil(query_obj.fields) and type(query_obj.fields) == "table" then
    for _, f in ipairs(query_obj.fields) do
      local desc = (not is_nil(f.description) and type(f.description) == "string") and f.description or ""
      local f_args = (not is_nil(f.args) and type(f.args) == "table") and f.args or {}
      queries[#queries + 1] = {
        kind = "Query",
        name = f.name,
        description = desc,
        args = f_args,
        formatted_args = M.format_args(f_args),
        return_type = M.format_type(f.type),
        raw_type = f.type,
        core_type_name = M.unwrap_type_name(f.type),
        field_def = f,
      }
    end
  end

  local mutation_type_name = (not is_nil(schema_root.mutationType) and type(schema_root.mutationType) == "table" and schema_root.mutationType.name) or nil
  if mutation_type_name then
    local mutation_obj = types_map[mutation_type_name]
    if mutation_obj and not is_nil(mutation_obj.fields) and type(mutation_obj.fields) == "table" then
      for _, f in ipairs(mutation_obj.fields) do
        local desc = (not is_nil(f.description) and type(f.description) == "string") and f.description or ""
        local f_args = (not is_nil(f.args) and type(f.args) == "table") and f.args or {}
        mutations[#mutations + 1] = {
          kind = "Mutation",
          name = f.name,
          description = desc,
          args = f_args,
          formatted_args = M.format_args(f_args),
          return_type = M.format_type(f.type),
          raw_type = f.type,
          core_type_name = M.unwrap_type_name(f.type),
          field_def = f,
        }
      end
    end
  end

  table.sort(queries, function(a, b) return a.name < b.name end)
  table.sort(mutations, function(a, b) return a.name < b.name end)

  return {
    raw = schema_root,
    types = types_map,
    queries = queries,
    mutations = mutations,
  }
end

---Generate representative subfields for an object type.
---@param type_name string
---@param types_map table<string, table>
---@param depth? integer
---@return string[]
local function generate_subfields(type_name, types_map, depth)
  depth = depth or 1
  if depth > 3 then return { "id" } end

  local t = types_map[type_name]
  if not t or is_nil(t.fields) or type(t.fields) ~= "table" or #t.fields == 0 then return {} end

  local lines = {}
  local scalar_count = 0

  for _, field in ipairs(t.fields) do
    local field_core_type = M.unwrap_type_name(field.type)
    local target_type = types_map[field_core_type]
    local is_scalar = not target_type or target_type.kind == "SCALAR" or target_type.kind == "ENUM"

    if is_scalar and scalar_count < 4 then
      lines[#lines + 1] = field.name
      scalar_count = scalar_count + 1
    elseif not is_scalar and (field.name == "results" or field.name == "nodes" or field.name == "info" or field.name == "edges") then
      local inner_fields = generate_subfields(field_core_type, types_map, depth + 1)
      if #inner_fields > 0 then
        lines[#lines + 1] = field.name .. " {"
        for _, inner in ipairs(inner_fields) do
          lines[#lines + 1] = "  " .. inner
        end
        lines[#lines + 1] = "}"
      end
    end
  end

  if #lines == 0 and #t.fields > 0 then
    lines[#lines + 1] = t.fields[1].name
  end

  return lines
end

---Generate a ready-to-run GraphQL operation snippet from a query/mutation item.
---@param item table
---@param schema table
---@return string
function M.generate_snippet(item, schema)
  local op_type = item.kind:lower()
  local op_name = (item.kind == "Query" and "Get" or "Do") .. item.name:gsub("^%l", string.upper)
  local types_map = schema.types or {}

  -- Format arguments
  local args_str = ""
  if item.args and #item.args > 0 then
    local arg_pairs = {}
    for _, a in ipairs(item.args) do
      local core_arg_type = M.unwrap_type_name(a.type)
      local val = "null"
      if core_arg_type == "Int" then val = "1"
      elseif core_arg_type == "String" then val = '"test"'
      elseif core_arg_type == "Boolean" then val = "true"
      elseif core_arg_type == "ID" then val = '"1"'
      else val = "{}" end
      arg_pairs[#arg_pairs + 1] = a.name .. ": " .. val
    end
    args_str = "(" .. table.concat(arg_pairs, ", ") .. ")"
  end

  local subfields = generate_subfields(item.core_type_name, types_map, 1)
  local lines = {}
  lines[#lines + 1] = op_type .. " " .. op_name .. " {"
  lines[#lines + 1] = "  " .. item.name .. args_str .. " {"
  for _, sf in ipairs(subfields) do
    lines[#lines + 1] = "    " .. sf
  end
  lines[#lines + 1] = "  }"
  lines[#lines + 1] = "}"

  return table.concat(lines, "\n")
end

return M
