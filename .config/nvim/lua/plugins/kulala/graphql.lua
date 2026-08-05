-- Context-correct embedded GraphQL completion and safe field documentation.

local M = {}
local graphql_client

local function clean_str(val)
  if type(val) == "string" and val ~= "" then return val end
  return nil
end

local function unwrap_type_name(type_obj)
  if not type_obj then return nil end
  if type_obj.kind == "NON_NULL" then
    local inner = unwrap_type_name(type_obj.ofType)
    return inner and (inner .. "!")
  elseif type_obj.kind == "LIST" then
    local inner = unwrap_type_name(type_obj.ofType)
    return inner and ("[" .. inner .. "]")
  elseif type_obj.name and type(type_obj.name) == "string" and type_obj.name ~= "" then
    return type_obj.name
  end
  return clean_str(type_obj.kind)
end

local schema_cache = nil
local schema_mtime = nil

function M.clear_cache()
  schema_cache = nil
  schema_mtime = nil
end

local function get_schema_types()
  if vim.fn.executable("sqlite3") ~= 1 then return nil end
  local bridge = require("kulala.cmd.kulala_core_bridge")
  local db = vim.fs.joinpath(bridge.effective_data_dir(), "kulala.db")
  local stat = vim.uv.fs_stat(db)
  if not stat then return nil end

  local mtime = stat.mtime.sec
  if schema_cache and schema_mtime == mtime then
    return schema_cache
  end

  local raw = vim.fn.system({ "sqlite3", db, "select schema_json from graphql_schemas" })
  if vim.v.shell_error ~= 0 then return nil end

  local types_map = {}
  local types_list = {}
  for schema_json in raw:gmatch("[^\n]+") do
    local ok, schema = pcall(vim.json.decode, schema_json)
    if ok and schema and schema.data and schema.data.__schema and schema.data.__schema.types then
      for _, item in ipairs(schema.data.__schema.types) do
        if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
          types_map[item.name] = item
          table.insert(types_list, item)
        end
      end
    end
  end

  schema_cache = { map = types_map, list = types_list }
  schema_mtime = mtime
  return schema_cache
end

local function schema_type_info(type_name)
  local cache = get_schema_types()
  return cache and cache.map[type_name]
end

local function cached_input_items(type_name)
  local item = schema_type_info(type_name)
  if not item or type(item.inputFields) ~= "table" then return nil end
  local result = {}
  for _, field in ipairs(item.inputFields) do
    if type(field.name) == "string" then
      local quoted_key = '"' .. field.name .. '"'
      local type_str = unwrap_type_name(field.type)
      local clean_tname = type_str and type_str:gsub("[!%[%]]", "")
      local field_type_info = clean_tname and schema_type_info(clean_tname)
      local is_object = field_type_info and field_type_info.kind == "INPUT_OBJECT"

      local insert_text = is_object and (quoted_key .. ": {\n  $0\n}") or (quoted_key .. ": ")
      result[#result + 1] = {
        label = quoted_key,
        detail = type_str,
        documentation = clean_str(field.description),
        insertText = insert_text,
        insertTextFormat = is_object and 2 or 1,
      }
    end
  end
  return result
end

local function cached_enum_items(type_name, field_name, value_quoted)
  local parent_info = schema_type_info(type_name)
  if not parent_info or type(parent_info.inputFields) ~= "table" then return nil end
  local field = vim.iter(parent_info.inputFields):find(function(item) return item.name == field_name end)
  local enum_type = field and field.type
  while enum_type and type(enum_type.name) ~= "string" do enum_type = enum_type.ofType end
  local enum_name = enum_type and clean_str(enum_type.name)
  if not enum_name then return nil end
  local enum_info = schema_type_info(enum_name)
  if not enum_info or type(enum_info.enumValues) ~= "table" then return nil end

  local result = {}
  for _, value in ipairs(enum_info.enumValues) do
    if type(value.name) == "string" then
      result[#result + 1] = {
        -- JSON variables already have the surrounding quotes. Keeping the
        -- label unquoted lets blink match `"F` against `FULL` and replace
        -- only the value inside the string.
        label = value.name,
        filterText = value.name,
        detail = clean_str(enum_name),
        documentation = clean_str(value.description),
        insertText = value_quoted and value.name or ('"' .. value.name .. '"'),
      }
    end
  end
  return result
end

local function cached_field_input_items(type_name, field_name)
  local parent_info = schema_type_info(type_name)
  if not parent_info or type(parent_info.inputFields) ~= "table" then return nil end
  local field = vim.iter(parent_info.inputFields):find(function(item) return item.name == field_name end)
  local field_type_name = field and unwrap_type_name(field.type)
  if not field_type_name then return nil end

  local clean_tname = field_type_name:gsub("[!%[%]]", "")
  local field_type_info = schema_type_info(clean_tname)
  if not field_type_info or type(field_type_info.inputFields) ~= "table" then return nil end

  local result = {}
  local snippet = "{\n  $0\n}"
  result[#result + 1] = {
    label = snippet,
    detail = clean_tname,
    insertText = snippet,
    insertTextFormat = 2,
  }
  for _, f in ipairs(field_type_info.inputFields) do
    if type(f.name) == "string" then
      local quoted_key = '"' .. f.name .. '"'
      local type_str = unwrap_type_name(f.type)
      local clean_ftname = type_str and type_str:gsub("[!%[%]]", "")
      local f_type_info = clean_ftname and schema_type_info(clean_ftname)
      local is_obj = f_type_info and f_type_info.kind == "INPUT_OBJECT"
      local insert_text = is_obj and (quoted_key .. ": {\n  $0\n}") or (quoted_key .. ": ")
      result[#result + 1] = {
        label = quoted_key,
        detail = type_str,
        documentation = clean_str(f.description),
        insertText = insert_text,
        insertTextFormat = is_obj and 2 or 1,
      }
    end
  end
  return result
end

local function normalize_value_items(items, value_quoted)
  if type(items) ~= "table" then return items end
  for _, item in ipairs(items) do
    if type(item) == "table" and type(item.label) == "string" then
      local name = item.label:gsub('^"(.*)"$', "%1")
      item.label = name
      item.filterText = name
      item.insertText = value_quoted and name or ('"' .. name .. '"')
    end
  end
  return items
end

local function cached_type_names()
  local cache = get_schema_types()
  if not cache then return nil end
  local result = {}
  for _, item in ipairs(cache.list) do
    if item.name then
      result[#result + 1] = {
        label = item.name,
        detail = clean_str(item.kind),
        documentation = clean_str(item.description),
        insertText = item.name,
      }
    end
  end
  return result
end

function M.health(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local checks = {}
  local has_failure = false
  local function add(ok, label, fix)
    if not ok then has_failure = true end
    checks[#checks + 1] = (ok and "✓ " or "✗ ") .. label .. (not ok and (" — " .. fix) or "")
  end
  add(vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest", "HTTP buffer", "use filetype http/rest")
  add(graphql_client(bufnr) ~= nil, "kulala-core-lsp completion", "restart LSP or check :LspInfo")
  local env_ok, env
  if vim.api.nvim_buf_is_valid(bufnr) then
    env_ok, env = pcall(function()
      return vim.api.nvim_buf_call(bufnr, function() return require("kulala.parser.env").get_env() end)
    end)
  end
  local has_url = false
  if env_ok and type(env) == "table" then
    for _, value in pairs(env) do
      if type(value) == "string" and value:match("^https?://") then has_url = true break end
    end
  end
  if not has_url and env_ok then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
      local key = line:match("GRAPHQL%s+{{([^}]+)}}")
      if key and type(env[key]) == "string" and vim.trim(env[key]) ~= "" then has_url = true break end
    end
  end
  if not has_url then
    local process_url = vim.fn.getenv("URL")
    has_url = type(process_url) == "string" and process_url:match("^https?://") ~= nil
  end
  add(has_url, "active environment endpoint", "set a GraphQL URL in http-client.env.json")
  local cursor = vim.api.nvim_win_get_cursor(0)
  add(M.is_context(bufnr, cursor[1] - 1, cursor[2]), "GraphQL completion context", "place cursor inside a query selection")
  local message = table.concat(checks, "\n")
  vim.notify(message, has_failure and vim.log.levels.WARN or vim.log.levels.INFO, {
    title = "Kulala GraphQL Health",
  })
  return checks
end

graphql_client = function(bufnr)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if client.name == "kulala-core-lsp" and client:supports_method("textDocument/completion", bufnr) then
      return client
    end
  end
end

local function node_at(bufnr, row, col)
  pcall(function()
    local parser = vim.treesitter.get_parser(bufnr)
    parser:parse()
  end)
  local ok, node = pcall(vim.treesitter.get_node, {
    bufnr = bufnr,
    pos = { row, math.max(col - 1, 0) },
    ignore_injections = false,
  })
  return ok and node or nil
end

local function ancestor(node, wanted)
  while node do
    if wanted[node:type()] then return node end
    node = node:parent()
  end
end

local function direct_selection(node)
  for child in node:iter_children() do
    if child:named() and child:type() == "selection_set" then return child end
  end
end

local function header_before_selection(bufnr, node)
  local selection = direct_selection(node)
  if not selection then return nil end
  local start_row, start_col = node:range()
  local end_row, end_col = selection:range()
  local text = vim.api.nvim_buf_get_text(bufnr, start_row, start_col, end_row, end_col, {})
  return vim.trim(table.concat(text, " "):gsub("%s+", " "))
end

local function operation_context(bufnr, row, col)
  local node = node_at(bufnr, row, col)
  local selection = ancestor(node, { selection_set = true })
  if not selection then return nil end

  local definition = ancestor(selection, {
    operation_definition = true,
    fragment_definition = true,
  })
  if not definition then return nil end

  local operation = header_before_selection(bufnr, definition)
  if not operation or operation == "" then return nil end

  local fields = {}
  local cursor = selection:parent()
  while cursor and cursor ~= definition do
    if cursor:type() == "field" then
      local field = header_before_selection(bufnr, cursor)
      if field and field ~= "" then table.insert(fields, 1, field) end
    end
    cursor = cursor:parent()
  end
  return {
    definition = definition,
    fields = fields,
    operation = operation,
    selection = selection,
  }
end

local function text_operation_context(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row + 1, false)
  for index = #lines, 1, -1 do
    local operation = lines[index]:match("^%s*(query.-)%s*{%s*$")
      or lines[index]:match("^%s*(mutation.-)%s*{%s*$")
      or lines[index]:match("^%s*(subscription.-)%s*{%s*$")
    if operation then
      return { operation = vim.trim(operation), fields = {} }
    end
  end
end

local function request_prefix(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  return require("plugins.kulala.schema").request_prefix(lines, row + 1)
end

local function query_operation_end_line(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local cursor_line = row + 1
  local block_start = 1
  for line = cursor_line, 1, -1 do
    if lines[line] and lines[line]:match("^%s*###") then
      block_start = line
      break
    end
  end

  local block_end = #lines
  for line = cursor_line + 1, #lines do
    if lines[line] and lines[line]:match("^%s*###") then
      block_end = line - 1
      break
    end
  end

  local method_line
  for line = block_start, block_end do
    if lines[line] and lines[line]:upper():match("^%s*GRAPHQL%s") then
      method_line = line
      break
    end
  end
  if not method_line then return nil end

  local header_end
  for line = method_line + 1, block_end do
    if lines[line] and lines[line]:match("^%s*$") then
      header_end = line
      break
    end
  end
  if not header_end then return nil end

  local op_start = header_end + 1
  local op_end = op_start
  local depth = 0
  local opened = false
  for line = op_start, block_end do
    local text = lines[line] or ""
    for char in text:gmatch("[{}]") do
      if char == "{" then
        depth = depth + 1
        opened = true
      elseif char == "}" then
        depth = depth - 1
      end
    end
    if opened and depth == 0 then
      op_end = line
      break
    end
  end
  return op_start, op_end
end

local function resolve_path_type(query_vars, path)
  if not path or #path == 0 then return nil end
  local root_var = path[1]
  local current_type = query_vars[root_var]
  if not current_type then return nil end

  for i = 2, #path do
    local field_name = path[i]
    local clean_tname = current_type:gsub("[!%[%]]", "")
    local type_info = schema_type_info(clean_tname)
    if not type_info or not type_info.inputFields then return nil end
    local field_obj = vim.iter(type_info.inputFields):find(function(f) return f.name == field_name end)
    if not field_obj then return nil end
    current_type = unwrap_type_name(field_obj.type)
  end
  return current_type and current_type:gsub("[!%[%]]", "")
end

local function active_json_path(text)
  local stack = {}
  local pending_key
  local index = 1

  while index <= #text do
    local char = text:sub(index, index)
    if char == '"' then
      local start = index + 1
      local value = {}
      index = start
      while index <= #text do
        local current = text:sub(index, index)
        if current == "\\" then
          local escaped = text:sub(index + 1, index + 1)
          if escaped ~= "" then value[#value + 1] = escaped end
          index = index + 2
        elseif current == '"' then
          break
        else
          value[#value + 1] = current
          index = index + 1
        end
      end

      local after = index + 1
      while after <= #text and text:sub(after, after):match("%s") do after = after + 1 end
      if text:sub(after, after) == ":" then
        pending_key = table.concat(value)
      else
        pending_key = nil
      end
      index = after
    elseif char == "{" then
      stack[#stack + 1] = pending_key
      pending_key = nil
      index = index + 1
    elseif char == "}" then
      stack[#stack] = nil
      pending_key = nil
      index = index + 1
    elseif char == "[" or char == "," then
      pending_key = nil
      index = index + 1
    else
      index = index + 1
    end
  end

  local path = {}
  for _, key in ipairs(stack) do
    if key and key ~= "" then path[#path + 1] = key end
  end
  return path
end

local function variable_context(bufnr, row, col)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text = table.concat(lines, "\n")

  local query_vars = {}
  local query_vars_list = {}
  local first_var, first_typ
  for v_name, t_name in text:gmatch("%$(%w+)%s*:%s*([%w_%[%]!]+)") do
    if not first_var then first_var, first_typ = v_name, t_name end
    query_vars[v_name] = t_name
    table.insert(query_vars_list, { variable = v_name, type_name = t_name })
  end
  if not first_var then return nil end

  local field, argument = text:match("([_%w]+)%s*%(%s*([_%w]+)%s*:%s*%$" .. first_var)

  local op_start, op_end = query_operation_end_line(bufnr, row)
  local json_start = (op_end or 0) + 1

  local json_text = {}
  for line_idx = json_start, row + 1 do
    local line_str = lines[line_idx] or ""
    if line_idx == row + 1 then
      line_str = line_str:sub(1, col or #line_str)
    end
    table.insert(json_text, line_str)
  end
  local prefix_str = table.concat(json_text, "\n")
  local json_depth = 0
  for char in prefix_str:gmatch("[{}]") do
    if char == "{" then
      json_depth = json_depth + 1
    elseif char == "}" then
      json_depth = json_depth - 1
    end
  end

  local json_path = active_json_path(prefix_str)

  local line = (vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false) or {})[1] or ""
  local line_prefix = line:sub(1, col or #line)
  local key_before_colon, value_prefix = line_prefix:match('.*"([_%w]+)"%s*:%s*([^,{}]*)$')
  local input_field = nil
  if key_before_colon and not query_vars[key_before_colon] then
    input_field = key_before_colon
  end

  local target_type = resolve_path_type(query_vars, json_path) or first_typ

  return {
    variable = json_path[1] or first_var,
    type_name = target_type or first_typ,
    root_type_name = first_typ,
    json_path = json_path,
    query_vars_list = query_vars_list,
    query_vars = query_vars,
    field = field or "query",
    argument = argument or "filter",
    input_field = input_field,
    value_quoted = value_prefix and value_prefix:match('^%s*"') ~= nil,
    json_depth = json_depth,
    is_json_variable = true,
  }
end

local function build_variable_probe(bufnr, row, col)
  local context = variable_context(bufnr, row, col)
  local prefix = request_prefix(bufnr, 0)
  if not context or not prefix then return nil end
  local lines = vim.deepcopy(prefix)
  lines[#lines + 1] = string.format(
    "query __KulalaVariableProbe($%s: %s = {",
    context.variable,
    context.root_type_name or context.type_name
  )

  -- A blank object probe is enough for input-field completion, but it gives
  -- the LSP no type information when the cursor is on an enum value. Mirror
  -- the active JSON path and put the cursor after the GraphQL field colon so
  -- kulala-core can return enum members directly as a second source.
  local path = context.json_path or {}
  local nested_depth = math.max(#path - 1, 0)
  for index = 2, #path do
    lines[#lines + 1] = string.rep("  ", index - 1) .. path[index] .. ": {"
  end

  local value_indent = string.rep("  ", nested_depth + 1)
  local probe_field = context.input_field
  if probe_field then
    lines[#lines + 1] = value_indent .. probe_field .. ": "
    local position = { line = #lines - 1, character = #value_indent + #probe_field + 2 }
    for index = nested_depth, 0, -1 do
      lines[#lines + 1] = string.rep("  ", index) .. "}"
    end
    lines[#lines + 1] = ("  ) { %s(%s: $%s) { __typename } }"):format(context.field, context.argument, context.variable)
    lines[#lines + 1] = "}"
    return lines, position, context
  end

  lines[#lines + 1] = value_indent
  local position = { line = #lines - 1, character = #value_indent }
  for index = nested_depth, 0, -1 do
    lines[#lines + 1] = string.rep("  ", index) .. "}"
  end
  lines[#lines + 1] = ("  ) { %s(%s: $%s) { __typename } }"):format(context.field, context.argument, context.variable)
  lines[#lines + 1] = "}"
  return lines, position, context
end

function M.build_probe(bufnr, row, col)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "http" and filetype ~= "rest" then return nil end

  local op_start, op_end = query_operation_end_line(bufnr, row)
  local is_in_json = op_end and (row + 1 > op_end)

  if is_in_json then
    local variable = variable_context(bufnr, row, col)
    if variable then return build_variable_probe(bufnr, row, col) end
  end

  local context = operation_context(bufnr, row, col) or text_operation_context(bufnr, row)
  local prefix = context and request_prefix(bufnr, row)
  if not context or not prefix then return build_variable_probe(bufnr, row, col) end

  local lines = vim.deepcopy(prefix)
  if not context.selection then
    context.is_header = true
    lines[#lines + 1] = context.operation .. " {"
    lines[#lines + 1] = "  __typename"
    lines[#lines + 1] = "}"
    local position = { line = #lines - 2, character = #lines[#lines - 1] }
    return lines, position, context
  end

  lines[#lines + 1] = context.operation .. " {"
  for index, field in ipairs(context.fields) do
    lines[#lines + 1] = string.rep("  ", index) .. field .. " {"
  end

  local indent = string.rep("  ", #context.fields + 1)
  lines[#lines + 1] = indent
  local position = { line = #lines - 1, character = #indent }
  for index = #context.fields, 0, -1 do
    lines[#lines + 1] = string.rep("  ", index) .. "}"
  end
  return lines, position, context
end

function M.is_context(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cursor = row and { row + 1, col or 0 } or vim.api.nvim_win_get_cursor(0)
  return M.build_probe(bufnr, cursor[1] - 1, cursor[2]) ~= nil
end

local function cleanup(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end

function M.request(bufnr, row, col, callback)
  local client = graphql_client(bufnr)
  local lines, position, context = M.build_probe(bufnr, row, col)
  if not client or not lines then
    callback("GraphQL completion context unavailable")
    return function() end
  end

  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].kulala_synthetic = true
  local source_path = vim.api.nvim_buf_get_name(bufnr)
  local source_dir = source_path ~= "" and vim.fs.dirname(source_path) or vim.fn.getcwd()
  vim.api.nvim_buf_set_name(
    scratch,
    vim.fs.joinpath(source_dir, (".kulala-graphql-completion-%d.http"):format(scratch))
  )
  vim.bo[scratch].bufhidden = "wipe"
  vim.bo[scratch].swapfile = false
  vim.bo[scratch].filetype = "http"
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
  vim.lsp.buf_attach_client(scratch, client.id)

  local completed = false
  local timer
  local function finish(error, response)
    if completed then return end
    completed = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if not error and response and context then
      if context.is_json_variable and context.type_name then
        local input_items
        if context.input_field then
          input_items = cached_enum_items(context.type_name, context.input_field, context.value_quoted)
          if not input_items or #input_items == 0 then
            input_items = cached_field_input_items(context.type_name, context.input_field)
          end
        end
        -- Keep enum/value items returned by kulala-core when the local SQLite
        -- schema is unavailable. The old fallback replaced them with input
        -- field names, which made enum completion silently disappear.
        if context.is_json_variable and context.input_field and (not input_items or #input_items == 0)
            and response.items and #response.items > 0 then
          input_items = normalize_value_items(response.items, context.value_quoted)
        end
        if not input_items or #input_items == 0 then
          if context.json_depth and context.json_depth <= 1 then
            input_items = {}
            for _, item in ipairs(context.query_vars_list or { { variable = context.variable, type_name = context.type_name } }) do
              local quoted_var = '"' .. item.variable .. '"'
              local clean_tname = item.type_name:gsub("[!%[%]]", "")
              local type_info = schema_type_info(clean_tname)
              local is_object = type_info and type_info.kind == "INPUT_OBJECT"
              local snippet = is_object and ('"%s": {\n  $0\n}'):format(item.variable) or ('"%s": $0'):format(item.variable)
              input_items[#input_items + 1] = {
                label = quoted_var,
                detail = item.type_name,
                insertText = snippet,
                insertTextFormat = 2,
              }
            end
          else
            input_items = cached_input_items(context.type_name) or {}
          end
        end
        if input_items and #input_items > 0 then response.items = input_items end
      elseif context.is_header then
        local type_items = cached_type_names()
        if type_items and #type_items > 0 then
          response.items = vim.list_extend(type_items, response.items or {})
        end
      end
    end
    callback(error, response)
    cleanup(scratch)
  end

  local success, request_id = client:request("textDocument/completion", {
    textDocument = { uri = vim.uri_from_bufnr(scratch) },
    position = position,
    context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
  }, finish, bufnr)

  if not success and not completed then
    finish("GraphQL completion request failed")
  elseif not completed then
    timer = vim.defer_fn(function()
      finish("GraphQL completion request timed out")
    end, 5000)
  end

  return function()
    if completed then return end
    completed = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if request_id then client:cancel_request(request_id) end
    cleanup(scratch)
  end
end

function M.items(response)
  local source = type(response) == "table" and (response.items or response) or {}
  local items = {}
  for _, raw_item in ipairs(source) do
    if type(raw_item) == "table" and type(raw_item.label) == "string" and raw_item.label ~= "" then
      local item = vim.deepcopy(raw_item)
      -- Synthetic probe ranges must never be applied to the user's document.
      item.textEdit = nil
      item.textEditText = nil
      item.additionalTextEdits = nil

      if type(item.detail) ~= "string" then item.detail = nil end
      if type(item.insertText) ~= "string" then item.insertText = nil end
      if type(item.documentation) ~= "string" and type(item.documentation) ~= "table" then
        item.documentation = nil
      end

      items[#items + 1] = item
    end
  end
  return items
end

local function field_name(bufnr, row, col)
  local field = ancestor(node_at(bufnr, row, col), { field = true })
  if not field then return nil end
  local text = vim.trim(vim.treesitter.get_node_text(field, bufnr))
  local alias = text:match("^[_%a][_%w]*%s*:%s*([_%a][_%w]*)")
  return alias or text:match("^([_%a][_%w]*)")
end

local function documentation(item)
  if type(item.documentation) == "string" then return item.documentation end
  if type(item.documentation) == "table" then return item.documentation.value end
  return nil
end

local function format_type_hover(info)
  if not info then return nil end
  local lines_out = {
    ("## `%s`"):format(info.name),
    "",
    ("Kind: `%s`"):format(info.kind or "Unknown"),
  }
  if type(info.description) == "string" and info.description ~= "" then
    lines_out[#lines_out + 1] = ""
    lines_out[#lines_out + 1] = info.description
  end
  if type(info.inputFields) == "table" and #info.inputFields > 0 then
    lines_out[#lines_out + 1] = ""
    lines_out[#lines_out + 1] = "### Input Fields:"
    for _, f in ipairs(info.inputFields) do
      local t_name = unwrap_type_name(f.type) or "Unknown"
      lines_out[#lines_out + 1] = ("- `%s`: `%s`"):format(f.name, t_name)
    end
  end
  if type(info.enumValues) == "table" and #info.enumValues > 0 then
    lines_out[#lines_out + 1] = ""
    lines_out[#lines_out + 1] = "### Enum Values:"
    for _, v in ipairs(info.enumValues) do
      lines_out[#lines_out + 1] = ("- `%s`"):format(v.name)
    end
  end
  return lines_out
end

local function schema_hover_lines(bufnr, row, col)
  local cword = vim.fn.expand("<cword>")
  if not cword or cword == "" then return nil end
  local word = cword:gsub('^"*(.-)"*$', "%1"):gsub("^%$(.*)$", "%1")
  local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text = table.concat(buf_lines, "\n")
  local var, typ = text:match("%$(%w+)%s*:%s*([%w_%[%]!]+)")

  -- 1. Direct type match
  local direct = schema_type_info(word)
  if direct then return format_type_hover(direct) end

  -- 2. Variable name match
  if var and (word == var or word == "$" .. var) then
    local var_type_info = schema_type_info(typ)
    local h = format_type_hover(var_type_info) or {}
    table.insert(h, 1, ("## Variable `$%s`"):format(var))
    table.insert(h, 2, "")
    return h
  end

  -- 3. Input field match on variable type
  if typ then
    local var_type_info = schema_type_info(typ)
    if var_type_info and type(var_type_info.inputFields) == "table" then
      for _, f in ipairs(var_type_info.inputFields) do
        if f.name == word then
          local field_type_name = unwrap_type_name(f.type)
          local base_type_name = field_type_name and field_type_name:gsub("[!%[%]]", "")
          local field_type_info = base_type_name and schema_type_info(base_type_name)
          local out = {
            ("## Field `%s`"):format(f.name),
            "",
            ("Type: `%s` (on `%s`)"):format(field_type_name or "Unknown", typ),
          }
          if field_type_info then
            local formatted = format_type_hover(field_type_info)
            if formatted then
              out[#out + 1] = ""
              vim.list_extend(out, formatted)
            end
          end
          return out
        end
      end
    end
  end

  -- 4. Enum value match
  if typ then
    local var_type_info = schema_type_info(typ)
    if var_type_info and type(var_type_info.inputFields) == "table" then
      for _, f in ipairs(var_type_info.inputFields) do
        local field_type_name = f.type and (f.type.name or (f.type.ofType and f.type.ofType.name))
        local field_type_info = field_type_name and schema_type_info(field_type_name)
        if field_type_info and type(field_type_info.enumValues) == "table" then
          for _, val in ipairs(field_type_info.enumValues) do
            if val.name == word then
              return {
                ("## Enum Value `%s`"):format(val.name),
                "",
                ("Enum Type: `%s`"):format(field_type_info.name),
              }
            end
          end
        end
      end
    end
  end
end

function M.hover()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]

  local hover_lines = schema_hover_lines(bufnr, row, col)
  if hover_lines and #hover_lines > 0 then
    vim.lsp.util.open_floating_preview(hover_lines, "markdown", {
      border = "rounded",
      close_events = { "CursorMoved", "CursorMovedI", "BufHidden", "InsertCharPre" },
      focusable = false,
    })
    return
  end

  local name = field_name(bufnr, row, col)
  if not name then
    require("core.notify").notify("kulala_hover_not_field")
    return
  end

  M.request(bufnr, row, col, function(error, response)
    if error then
      require("core.notify").notify("kulala_hover_failed", tostring(error))
      return
    end
    local match = vim.iter(M.items(response)):find(function(item) return item.label == name end)
    if not match then
      require("core.notify").notify("kulala_hover_empty", name)
      return
    end

    local lines = {
      ("## `%s`"):format(match.label),
      "",
      ("Type: `%s`"):format(match.detail or "Unknown"),
    }
    local docs = documentation(match)
    if docs and docs ~= "" then
      lines[#lines + 1] = ""
      vim.list_extend(lines, vim.split(docs, "\n", { plain = true }))
    else
      lines[#lines + 1] = ""
      lines[#lines + 1] = "_No schema documentation provided._"
    end
    vim.lsp.util.open_floating_preview(lines, "markdown", {
      border = "rounded",
      close_events = { "CursorMoved", "CursorMovedI", "BufHidden", "InsertCharPre" },
      focusable = false,
    })
  end)
end

M._test = {
  field_name = field_name,
  operation_context = operation_context,
}

return M
