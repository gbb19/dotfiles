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

---Format a placeholder value for an argument or input field based on its GraphQL type.
---@param type_node table
---@param types_map table<string, table>
---@param depth? integer
---@return string
local function generate_arg_value(type_node, types_map, depth)
  depth = depth or 1
  if depth > 2 then return "{}" end

  local core_type = M.unwrap_type_name(type_node)
  local target_type = types_map and types_map[core_type]

  if target_type and target_type.kind == "INPUT_OBJECT" and not is_nil(target_type.inputFields) and #target_type.inputFields > 0 then
    local inner_pairs = {}
    for _, inf in ipairs(target_type.inputFields) do
      local val = generate_arg_value(inf.type, types_map, depth + 1)
      inner_pairs[#inner_pairs + 1] = inf.name .. ": " .. val
    end
    return "{ " .. table.concat(inner_pairs, ", ") .. " }"
  elseif core_type == "Int" then
    return "1"
  elseif core_type == "Float" then
    return "1.0"
  elseif core_type == "Boolean" then
    return "true"
  elseif core_type == "ID" then
    return '"1"'
  elseif core_type == "String" then
    return '"test"'
  else
    return "null"
  end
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
      local val = generate_arg_value(a.type, types_map, 1)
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

---Generate an input object snippet template with tabstops for each field.
---@param type_name string
---@param types_map table<string, table>
---@param inline? boolean
---@param is_json? boolean
---@return string
function M.generate_input_object_snippet(type_name, types_map, inline, is_json)
  local t = types_map and types_map[type_name]
  if not t or is_nil(t.inputFields) or #t.inputFields == 0 then
    return "{}"
  end
  local pairs = {}
  for idx, inf in ipairs(t.inputFields) do
    local core = M.unwrap_type_name(inf.type)
    local target_t = types_map[core]
    local val = '""'
    if core == "Int" then
      val = "${" .. idx .. ":0}"
    elseif core == "Float" then
      val = "${" .. idx .. ":0.0}"
    elseif core == "Boolean" then
      val = "${" .. idx .. ":true}"
    elseif core == "String" then
      val = '"${' .. idx .. ':' .. inf.name .. '}"'
    elseif core == "ID" then
      val = '"${' .. idx .. ':1}"'
    elseif target_t and target_t.kind == "ENUM" and not is_nil(target_t.enumValues) and #target_t.enumValues > 0 then
      if is_json then
        val = '"${' .. idx .. ':' .. target_t.enumValues[1].name .. '}"'
      else
        val = "${" .. idx .. ":" .. target_t.enumValues[1].name .. "}"
      end
    elseif target_t and target_t.kind == "INPUT_OBJECT" then
      val = "{}"
    else
      val = '"${' .. idx .. '}"'
    end
    local key_fmt = is_json and ('"' .. inf.name .. '": ') or (inf.name .. ": ")
    pairs[#pairs + 1] = key_fmt .. val
  end
  if inline then
    return "{ " .. table.concat(pairs, ", ") .. " }"
  else
    return "{\n  " .. table.concat(pairs, ",\n  ") .. "\n}"
  end
end

---Generate a snippet value for a single input field definition.
---@param field_def table
---@param types_map table
---@param idx? integer
---@param is_json? boolean
---@return string snippet_val
function M.generate_input_field_value_snippet(field_def, types_map, idx, is_json)
  idx = idx or 1
  local core = M.unwrap_type_name(field_def.type)
  local target_t = types_map and types_map[core]
  if core == "Int" then
    return "${" .. idx .. ":0}"
  elseif core == "Float" then
    return "${" .. idx .. ":0.0}"
  elseif core == "Boolean" then
    return "${" .. idx .. ":true}"
  elseif core == "String" then
    return '"${' .. idx .. ':' .. field_def.name .. '}"'
  elseif core == "ID" then
    return '"${' .. idx .. ':1}"'
  elseif target_t and target_t.kind == "ENUM" and not is_nil(target_t.enumValues) and #target_t.enumValues > 0 then
    if is_json then
      return '"${' .. idx .. ':' .. target_t.enumValues[1].name .. '}"'
    else
      return "${" .. idx .. ":" .. target_t.enumValues[1].name .. "}"
    end
  elseif target_t and target_t.kind == "INPUT_OBJECT" then
    return M.generate_input_object_snippet(core, types_map, true, is_json)
  else
    return '"${' .. idx .. '}"'
  end
end

---Tokenize GraphQL query text into basic tokens.
---@param text string
---@return table[]
function M.tokenize(text)
  local tokens = {}
  local len = #text
  local i = 1

  while i <= len do
    local c = text:sub(i, i)

    if c == "#" then
      while i <= len and text:sub(i, i) ~= "\n" do
        i = i + 1
      end
    elseif c == '"' then
      local start = i
      if text:sub(i, i + 2) == '"""' then
        i = i + 3
        while i <= len and text:sub(i, i + 2) ~= '"""' do
          if text:sub(i, i) == "\\" then
            i = i + 2
          else
            i = i + 1
          end
        end
        i = math.min(len + 1, i + 3)
      else
        i = i + 1
        while i <= len and text:sub(i, i) ~= '"' and text:sub(i, i) ~= "\n" do
          if text:sub(i, i) == "\\" then
            i = i + 2
          else
            i = i + 1
          end
        end
        if i <= len and text:sub(i, i) == '"' then
          i = i + 1
        end
      end
      tokens[#tokens + 1] = { kind = "string", val = text:sub(start, i - 1) }
    elseif c:match("%s") then
      i = i + 1
    elseif c == "," then
      tokens[#tokens + 1] = { kind = ",", val = "," }
      i = i + 1
    elseif c == "{" or c == "}" or c == "(" or c == ")" or c == ":" or c == "@" or c == "!" or c == "[" or c == "]" then
      tokens[#tokens + 1] = { kind = c, val = c }
      i = i + 1
    elseif c == "." and text:sub(i, i + 2) == "..." then
      tokens[#tokens + 1] = { kind = "...", val = "..." }
      i = i + 3
    elseif c == "$" then
      local start = i
      i = i + 1
      while i <= len and text:sub(i, i):match("[%w_]") do
        i = i + 1
      end
      tokens[#tokens + 1] = { kind = "var", val = text:sub(start, i - 1) }
    elseif c:match("[%a_]") then
      local start = i
      while i <= len and text:sub(i, i):match("[%w_]") do
        i = i + 1
      end
      tokens[#tokens + 1] = { kind = "ident", val = text:sub(start, i - 1) }
    elseif c:match("[%d%-]") then
      local start = i
      i = i + 1
      while i <= len and text:sub(i, i):match("[%w_%.]") do
        i = i + 1
      end
      tokens[#tokens + 1] = { kind = "number", val = text:sub(start, i - 1) }
    else
      i = i + 1
    end
  end

  return tokens
end

---Resolve the GraphQL AST context and active type enclosing the cursor.
---@param text_up_to_cursor string
---@param schema? table
---@return { context: "selection"|"args"|"root", type_name?: string, type_def?: table, field_name?: string, parent_type?: string, field_def?: table, input_type_name?: string, arg_name?: string, arg_def?: table, input_field_name?: string, input_field_def?: table, is_value_pos?: boolean, stack?: table[] }
function M.resolve_cursor_context(text_up_to_cursor, schema)
  local tokens = M.tokenize(text_up_to_cursor)

  local default_query = "Query"
  local default_mutation = "Mutation"
  local default_subscription = "Subscription"

  if schema and schema.raw then
    if not is_nil(schema.raw.queryType) and type(schema.raw.queryType) == "table" and schema.raw.queryType.name then
      default_query = schema.raw.queryType.name
    end
    if not is_nil(schema.raw.mutationType) and type(schema.raw.mutationType) == "table" and schema.raw.mutationType.name then
      default_mutation = schema.raw.mutationType.name
    end
    if not is_nil(schema.raw.subscriptionType) and type(schema.raw.subscriptionType) == "table" and schema.raw.subscriptionType.name then
      default_subscription = schema.raw.subscriptionType.name
    end
  end

  local op_type = default_query
  local stack = {}

  local parens_depth = 0
  local current_arg_field = nil
  local current_arg_parent_type = nil
  local current_arg_name = nil
  local input_type_stack = {}
  local current_input_field = nil
  local in_value = false

  local last_ident = nil
  local prev_ident = nil
  local alias_seen = false
  local on_seen = false
  local fragment_type = nil

  -- Operation variables declared in query/mutation ($var: Type)
  local op_variables = {}
  local current_var_name = nil
  local last_op_var = nil

  -- Hurl GraphQL variables { ... } block tracking
  local in_variables = false
  local var_depth = 0
  local var_key_stack = {}
  local last_key = nil

  local function find_field_def(type_name, f_name)
    if not schema or not schema.types or not type_name then return nil end
    local t = schema.types[type_name]
    if not t or is_nil(t.fields) or type(t.fields) ~= "table" then return nil end
    for _, f in ipairs(t.fields) do
      if f.name == f_name then
        return f
      end
    end
    return nil
  end

  for _, tok in ipairs(tokens) do
    if tok.kind == "ident" then
      if in_variables then
        if in_value then
          in_value = false
        end
      elseif tok.val == "query" then
        op_type = default_query
      elseif tok.val == "mutation" then
        op_type = default_mutation
      elseif tok.val == "subscription" then
        op_type = default_subscription
      elseif tok.val == "on" then
        on_seen = true
      else
        if on_seen then
          fragment_type = tok.val
          on_seen = false
        elseif alias_seen and parens_depth == 0 then
          last_ident = tok.val
          alias_seen = false
        else
          prev_ident = last_ident
          last_ident = tok.val
        end

        if #stack == 0 and parens_depth > 0 and current_var_name then
          last_op_var = {
            name = current_var_name,
            type_name = tok.val,
          }
          op_variables[current_var_name] = last_op_var
          current_var_name = nil
        elseif parens_depth > 0 then
          if #input_type_stack > 0 then
            if not in_value then
              current_input_field = tok.val
            end
          else
            if not in_value then
              current_arg_name = tok.val
            end
          end
        end
      end
    elseif tok.kind == ":" then
      if in_variables then
        in_value = true
      elseif parens_depth > 0 then
        in_value = true
        if #input_type_stack == 0 then
          current_arg_name = last_ident
        end
      else
        alias_seen = true
      end
    elseif tok.kind == "," then
      if in_variables then
        in_value = false
        last_key = nil
      elseif parens_depth > 0 then
        in_value = false
        if #input_type_stack > 0 then
          current_input_field = nil
        else
          current_arg_name = nil
        end
      end
    elseif tok.kind == "string" then
      if in_variables then
        if not in_value then
          local raw = tok.val:match('^"(.*)"$') or tok.val
          last_key = raw
        else
          in_value = false
        end
      elseif parens_depth > 0 then
        in_value = false
      end
    elseif tok.kind == "number" then
      if in_variables then
        in_value = false
      elseif parens_depth > 0 then
        in_value = false
      end
    elseif tok.kind == "var" then
      if #stack == 0 and parens_depth > 0 then
        current_var_name = tok.val:sub(2)
      elseif parens_depth > 0 then
        in_value = false
      end
    elseif tok.kind == "!" then
      if last_op_var and #stack == 0 and parens_depth > 0 then
        last_op_var.is_non_null = true
        last_op_var.raw_type = last_op_var.type_name .. "!"
      end
    elseif tok.kind == "(" then
      if not in_variables then
        parens_depth = parens_depth + 1
        if parens_depth == 1 then
          current_arg_field = last_ident
          local parent = #stack > 0 and stack[#stack].type_name or op_type
          current_arg_parent_type = parent
          in_value = false
          current_arg_name = nil
        end
      end
    elseif tok.kind == ")" then
      if not in_variables then
        if parens_depth > 0 then
          parens_depth = parens_depth - 1
        end
        if parens_depth == 0 then
          last_ident = current_arg_field
          current_arg_field = nil
          current_arg_parent_type = nil
          current_arg_name = nil
          input_type_stack = {}
          current_input_field = nil
          in_value = false
        end
        current_var_name = nil
        last_op_var = nil
      end
    elseif tok.kind == "{" then
      if last_ident == "variables" and #stack == 0 then
        in_variables = true
        var_depth = 1
        last_ident = nil
        in_value = false
      elseif in_variables then
        var_depth = var_depth + 1
        in_value = false
        if last_key then
          var_key_stack[#var_key_stack + 1] = last_key
          last_key = nil
        end
      elseif parens_depth > 0 then
        in_value = false
        local target_input_type = nil
        if #input_type_stack == 0 then
          if current_arg_field and current_arg_parent_type and current_arg_name then
            local f_def = find_field_def(current_arg_parent_type, current_arg_field)
            if f_def and f_def.args then
              for _, a in ipairs(f_def.args) do
                if a.name == current_arg_name then
                  target_input_type = M.unwrap_type_name(a.type)
                  break
                end
              end
            end
          end
        else
          local parent_input_name = input_type_stack[#input_type_stack]
          local parent_input_t = schema and schema.types and schema.types[parent_input_name]
          if parent_input_t and parent_input_t.inputFields and current_input_field then
            for _, inf in ipairs(parent_input_t.inputFields) do
              if inf.name == current_input_field then
                target_input_type = M.unwrap_type_name(inf.type)
                break
              end
            end
          end
        end
        if target_input_type then
          input_type_stack[#input_type_stack + 1] = target_input_type
        end
        current_input_field = nil
        last_ident = nil
        prev_ident = nil
      else
        if #stack == 0 then
          stack[#stack + 1] = {
            type_name = op_type,
            field_name = op_type,
          }
        else
          local parent_type = stack[#stack].type_name
          local next_type = nil
          if fragment_type then
            next_type = fragment_type
            fragment_type = nil
          elseif last_ident then
            local f_def = find_field_def(parent_type, last_ident)
            if f_def then
              next_type = M.unwrap_type_name(f_def.type)
            end
          end
          stack[#stack + 1] = {
            type_name = next_type or "Any",
            field_name = last_ident,
          }
        end
        last_ident = nil
        prev_ident = nil
      end
    elseif tok.kind == "}" then
      if in_variables then
        var_depth = var_depth - 1
        if #var_key_stack > 0 then
          table.remove(var_key_stack)
        end
        if var_depth == 0 then
          in_variables = false
        end
        in_value = false
        last_key = nil
      elseif parens_depth > 0 then
        if #input_type_stack > 0 then
          table.remove(input_type_stack)
        end
        in_value = false
        current_input_field = nil
      else
        if #stack > 0 then
          table.remove(stack)
        end
        last_ident = nil
        prev_ident = nil
      end
    end
  end

  if in_variables then
    local active_var_name = #var_key_stack > 0 and var_key_stack[1] or nil
    local active_var = active_var_name and op_variables[active_var_name] or nil
    local active_input_type = active_var and active_var.type_name or nil
    if active_input_type and #var_key_stack > 1 then
      for idx = 2, #var_key_stack do
        local k = var_key_stack[idx]
        local t = schema and schema.types and schema.types[active_input_type]
        if t and t.inputFields then
          for _, inf in ipairs(t.inputFields) do
            if inf.name == k then
              active_input_type = M.unwrap_type_name(inf.type)
              break
            end
          end
        end
      end
    end

    local active_field_def = nil
    if active_input_type and last_key and schema and schema.types and schema.types[active_input_type] then
      local t = schema.types[active_input_type]
      if t and t.inputFields then
        for _, inf in ipairs(t.inputFields) do
          if inf.name == last_key then
            active_field_def = inf
            break
          end
        end
      end
    end

    return {
      context = "variables",
      var_depth = var_depth,
      op_variables = op_variables,
      active_var_name = active_var_name,
      active_input_type = active_input_type,
      active_field_name = last_key,
      active_field_def = active_field_def,
      is_value_pos = in_value,
    }
  elseif parens_depth > 0 then
    local field_def = nil
    if current_arg_parent_type and current_arg_field then
      field_def = find_field_def(current_arg_parent_type, current_arg_field)
    end
    local active_input_type = #input_type_stack > 0 and input_type_stack[#input_type_stack] or nil
    local active_input_field_def = nil
    if active_input_type and current_input_field and schema and schema.types and schema.types[active_input_type] then
      local in_t = schema.types[active_input_type]
      if not is_nil(in_t.inputFields) then
        for _, inf in ipairs(in_t.inputFields) do
          if inf.name == current_input_field then
            active_input_field_def = inf
            break
          end
        end
      end
    end

    local active_arg_def = nil
    if field_def and field_def.args and current_arg_name then
      for _, a in ipairs(field_def.args) do
        if a.name == current_arg_name then
          active_arg_def = a
          break
        end
      end
    end

    return {
      context = "args",
      field_name = current_arg_field,
      parent_type = current_arg_parent_type,
      field_def = field_def,
      input_type_name = active_input_type,
      arg_name = current_arg_name,
      arg_def = active_arg_def,
      input_field_name = current_input_field,
      input_field_def = active_input_field_def,
      is_value_pos = in_value,
      op_variables = op_variables,
    }
  elseif #stack > 0 then
    local current_scope = stack[#stack]
    local type_name = current_scope.type_name
    local type_def = (schema and schema.types) and schema.types[type_name] or nil
    return {
      context = "selection",
      type_name = type_name,
      type_def = type_def,
      field_name = current_scope.field_name,
      stack = stack,
      op_variables = op_variables,
    }
  else
    return {
      context = "root",
      op_type = op_type,
      op_variables = op_variables,
    }
  end
end

return M
