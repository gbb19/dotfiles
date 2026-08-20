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

-- Schema rows are endpoint-scoped.  Keep the last valid value per endpoint so
-- a refresh never falls back to another project's same-named type.
local schema_cache = {}
local schema_revision = {}
local schema_stat_revision = {}
local schema_checked_at = {}
local schema_loading = {}
local schema_generation = {}
local schema_epoch = 0

local DEFAULT_SCHEMA_TTL_MS = 2000
local MAX_SCHEMA_TTL_MS = 60 * 1000

local function monotonic_ms()
  if type(vim.uv.hrtime) == "function" then return vim.uv.hrtime() / 1000000 end
  return os.clock() * 1000
end

local function schema_ttl_ms()
  local configured = tonumber(vim.g.kulala_graphql_schema_ttl_ms)
  if configured and configured >= 0 then return math.min(configured, MAX_SCHEMA_TTL_MS) end
  return DEFAULT_SCHEMA_TTL_MS
end

function M.clear_cache()
  schema_epoch = schema_epoch + 1
  schema_cache = {}
  schema_revision = {}
  schema_stat_revision = {}
  schema_checked_at = {}
  schema_loading = {}
  schema_generation = {}
end

local function normalize_endpoint(value)
  if type(value) ~= "string" then return nil end
  value = vim.trim(value)
  if value == "" then return nil end
  local authority = value:match("^https?://([^/%?#]+)") or value
  authority = authority:gsub("^[^@]+@", "")
  authority = authority:gsub("%.$", "")
  return authority:lower()
end

--- Invalidate one endpoint after an owned schema update.  The generation
--- prevents an already-running sqlite callback from repopulating the cache
--- with a response captured before the update; its waiters are requeued by
--- load_schema_async below.  A nil endpoint intentionally clears all caches.
function M.invalidate_endpoint(value)
  local endpoint = normalize_endpoint(value)
  if not endpoint then
    M.clear_cache()
    return
  end
  schema_generation[endpoint] = (schema_generation[endpoint] or 0) + 1
  schema_cache[endpoint] = nil
  schema_revision[endpoint] = nil
  schema_stat_revision[endpoint] = nil
  schema_checked_at[endpoint] = nil
end

local function active_endpoint(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local env = {}
  local ok, parsed = pcall(function()
    return vim.api.nvim_buf_call(bufnr, function() return require("kulala.parser.env").get_env() end)
  end)
  if ok and type(parsed) == "table" then env = parsed end

  local variable_parser
  local function resolve(value)
    if type(value) ~= "string" then return nil end
    if value:match("^https?://") then return value end
    if not variable_parser then
      local parser_ok, parser = pcall(require, "kulala.parser.string_variables_parser")
      if parser_ok then variable_parser = parser end
    end
    if variable_parser and type(variable_parser.parse) == "function" then
      local parsed_value = variable_parser.parse(value, {}, env, true)
      if type(parsed_value) == "string" and parsed_value:match("^https?://") then return parsed_value end
    end
  end

  local function endpoint_in_range(first_line, last_line)
    for index = first_line, last_line do
      local line = lines[index] or ""
      local key = line:match("GRAPHQL%s+{{([^}]+)}}") or line:match("POST%s+{{([^}]+)}}")
      local value = key and resolve(env[key])
      if value then return normalize_endpoint(value) end
      local direct = line:match("^%s*GRAPHQL%s+(https?://%S+)") or line:match("^%s*POST%s+(https?://%S+)")
      if direct then return normalize_endpoint(direct) end
    end
  end

  -- A .http file may contain several requests with different hosts. Prefer
  -- the request block containing the source window's cursor; only fall back to
  -- the first request when the buffer is not displayed in a window.
  local cursor_line = 1
  local source_win = vim.fn.bufwinid(bufnr)
  if source_win ~= -1 and vim.api.nvim_win_is_valid(source_win) then
    cursor_line = vim.api.nvim_win_get_cursor(source_win)[1]
  end
  local block_start, block_end = 1, #lines
  for index = cursor_line, 1, -1 do
    if (lines[index] or ""):match("^%s*###") then
      block_start = index
      break
    end
  end
  for index = cursor_line + 1, #lines do
    if (lines[index] or ""):match("^%s*###") then
      block_end = index - 1
      break
    end
  end
  local endpoint = endpoint_in_range(block_start, block_end)
  if endpoint then return endpoint end
  endpoint = endpoint_in_range(1, #lines)
  if endpoint then return endpoint end
  local priority = { "GRAPHQL_URL", "graphql_url", "URL", "url", "HTTP_URL", "http_url", "ENDPOINT", "endpoint" }
  for _, key in ipairs(priority) do
    local value = resolve(env[key])
    if value then return normalize_endpoint(value) end
  end
  local process_url = vim.fn.getenv("URL") or vim.fn.getenv("GRAPHQL_URL")
  return normalize_endpoint(process_url)
end

M.resolve_endpoint = active_endpoint

local function decode_schema(raw)
  local ok, schema = pcall(vim.json.decode, raw or "")
  if not ok or type(schema) ~= "table" then return nil end
  return schema
end

local function build_schema(schema)
  local types_map, types_list, roots = {}, {}, {}
  local introspection = schema and schema.data and schema.data.__schema
  if introspection and type(introspection.types) == "table" then
    local function root_name(root) return type(root) == "table" and clean_str(root.name) or nil end
    -- vim.json.decode represents JSON null as vim.NIL (userdata), so all
    -- three optional root descriptors need an explicit table check.
    roots.query = root_name(introspection.queryType)
    roots.mutation = root_name(introspection.mutationType)
    roots.subscription = root_name(introspection.subscriptionType)
    for _, item in ipairs(introspection.types) do
      if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
        types_map[item.name] = item
        types_list[#types_list + 1] = item
      end
    end
  end
  return { map = types_map, list = types_list, roots = roots }
end

local function get_schema_types(bufnr)
  local endpoint = active_endpoint(bufnr)
  -- Endpoint-scoped caches are populated by load_schema_async. Never perform
  -- a blocking database read from completion or hover for a known endpoint.
  return endpoint and schema_cache[endpoint] or nil
end

local function schema_db_path()
  local ok_bridge, bridge = pcall(require, "kulala.cmd.kulala_core_bridge")
  if not ok_bridge or type(bridge.effective_data_dir) ~= "function" then return nil end
  local ok_dir, data_dir = pcall(bridge.effective_data_dir)
  if not ok_dir or type(data_dir) ~= "string" or data_dir == "" then return nil end
  return vim.fs.joinpath(data_dir, "kulala.db")
end

local function schema_file_revision(db)
  if not db then return "unavailable" end
  local stat = vim.uv.fs_stat(db)
  if not stat then return "missing" end
  local mtime = stat.mtime or {}
  local wal_stat = vim.uv.fs_stat(db .. "-wal")
  local wal_mtime = wal_stat and wal_stat.mtime or {}
  return table.concat({
    tostring(mtime.sec or 0),
    tostring(mtime.nsec or 0),
    tostring(stat.size or 0),
    tostring(wal_mtime.sec or 0),
    tostring(wal_mtime.nsec or 0),
    tostring(wal_stat and wal_stat.size or 0),
  }, ":")
end

local function schema_needs_refresh(endpoint)
  if not endpoint or schema_revision[endpoint] == nil then return true end
  -- Stat checks are cheap and preserve immediate invalidation for normal DB
  -- writes.  A bounded monotonic TTL also catches content/revision changes
  -- made without a visible mtime/size change (for example a same-size,
  -- same-second SQLite update) without ever reading sqlite on the UI thread.
  if schema_stat_revision[endpoint] ~= schema_file_revision(schema_db_path()) then return true end
  local checked_at = schema_checked_at[endpoint]
  return not checked_at or monotonic_ms() - checked_at >= schema_ttl_ms()
end

local function load_schema_async(bufnr, callback)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  callback = callback or function() end
  local endpoint = active_endpoint(bufnr)
  if not endpoint then
    callback(nil)
    return false
  end
  if vim.fn.executable("sqlite3") ~= 1 then
    schema_stat_revision[endpoint] = schema_file_revision(schema_db_path())
    schema_checked_at[endpoint] = monotonic_ms()
    if schema_cache[endpoint] == nil then schema_revision[endpoint] = "__sqlite_unavailable__" end
    callback(schema_cache[endpoint])
    return false
  end
  local db = schema_db_path()
  if not db then
    schema_stat_revision[endpoint] = "unavailable"
    schema_checked_at[endpoint] = monotonic_ms()
    if schema_cache[endpoint] == nil then schema_revision[endpoint] = "__unavailable__" end
    callback(schema_cache[endpoint])
    return false
  end
  if not vim.uv.fs_stat(db) then
    schema_stat_revision[endpoint] = schema_file_revision(db)
    schema_checked_at[endpoint] = monotonic_ms()
    if schema_cache[endpoint] == nil then schema_revision[endpoint] = "__missing__" end
    callback(schema_cache[endpoint])
    return false
  end
  local requested_stat_revision = schema_file_revision(db)

  local waiting = schema_loading[endpoint]
  if waiting then
    waiting[#waiting + 1] = { bufnr = bufnr, callback = callback }
    return true
  end
  local loading_group = { { bufnr = bufnr, callback = callback } }
  schema_loading[endpoint] = loading_group
  local epoch = schema_epoch
  local generation = schema_generation[endpoint] or 0
  local quoted = endpoint:gsub("'", "''")
  -- Do not use sqlite3's JSON output mode here. It JSON-escapes the complete
  -- introspection document a second time and is pathologically slow for real
  -- schemas (a 1.1 MB cache can take more than a minute). schema_json is
  -- already JSON, so return that one column verbatim and decode it directly.
  local query = "select schema_json from graphql_schemas where lower(host) = lower('" .. quoted .. "') limit 1"
  local function finish(result)
    -- Capture this process's waiters by identity. A global clear can replace
    -- schema_loading while this child is still running; the old callback must
    -- neither erase the new group nor strand its own callers.
    local callbacks = loading_group
    if schema_loading[endpoint] == loading_group then schema_loading[endpoint] = nil end
    if epoch ~= schema_epoch or generation ~= (schema_generation[endpoint] or 0) then
      -- The endpoint was invalidated while this child was running. Start a
      -- fresh coalesced load for every waiter instead of publishing the old
      -- response or leaving a completion request unresolved.
      for _, waiter in ipairs(callbacks) do
        if vim.api.nvim_buf_is_valid(waiter.bufnr) and active_endpoint(waiter.bufnr) == endpoint then
          load_schema_async(waiter.bufnr, waiter.callback)
        else
          waiter.callback(nil)
        end
      end
      return
    end
    local schema
    if result and result.code == 0 then schema = decode_schema(result.stdout) end
    -- Record the source stat even when sqlite returns an error or no matching
    -- endpoint. This bounds retries for a missing row while allowing the next
    -- DB write (including a same-second write with a different nanosecond/size)
    -- to trigger a normal completion refresh.
    local observed_stat_revision = schema_file_revision(db)
    local changed_during_load = observed_stat_revision ~= requested_stat_revision
    -- If the database changed while sqlite was reading it, do not mark the
    -- old response as current. Keep any previous valid cache and let the next
    -- normal caller issue a bounded refresh against the newer stat.
    schema_stat_revision[endpoint] = requested_stat_revision
    schema_checked_at[endpoint] = monotonic_ms()
    if schema then
      if not changed_during_load then
        -- This load was requested because the stat or TTL said the endpoint
        -- might have changed. Rebuild the one endpoint even when updated_at
        -- and file metadata are unchanged; SQLite content is authoritative.
        schema_cache[endpoint] = build_schema(schema)
        schema_revision[endpoint] = requested_stat_revision
      elseif schema_cache[endpoint] == nil then
        -- The DB changed during a cold read. Do not publish a response whose
        -- source is already stale; the stat mismatch will trigger a retry.
        schema_revision[endpoint] = nil
      end
    elseif schema_cache[endpoint] == nil then
      -- Remember a clean no-match result so hover/completion does not start a
      -- request loop for an endpoint which has not downloaded a schema.
      schema_revision[endpoint] = result and result.code == 0 and "__missing__" or "__error__"
    end
    -- The first buffer that requested a coalesced load may disappear or switch
    -- endpoints while another waiter is still valid. Validate each waiter
    -- independently so one stale source cannot discard a valid source's
    -- response.
    for _, waiter in ipairs(callbacks) do
      if vim.api.nvim_buf_is_valid(waiter.bufnr) and active_endpoint(waiter.bufnr) == endpoint then
        waiter.callback(schema_cache[endpoint])
      end
    end
  end
  local spawned, process = pcall(vim.system, {
    "sqlite3",
    "-batch",
    "-bail",
    "-readonly",
    "-noheader",
    "-list",
    db,
    query,
  }, { text = true }, vim.schedule_wrap(finish))
  if not spawned then
    finish({ code = -1, stderr = tostring(process) })
    return false
  end
  return true
end

M.refresh_schema = load_schema_async

local function schema_type_info(type_name, bufnr)
  local cache = get_schema_types(bufnr)
  return cache and cache.map[type_name]
end

local function cached_input_items(type_name, bufnr)
  local item = schema_type_info(type_name, bufnr)
  if not item or type(item.inputFields) ~= "table" then return nil end
  local result = {}
  for _, field in ipairs(item.inputFields) do
    if type(field.name) == "string" then
      local quoted_key = '"' .. field.name .. '"'
      local type_str = unwrap_type_name(field.type)
      local clean_tname = type_str and type_str:gsub("[!%[%]]", "")
      local field_type_info = clean_tname and schema_type_info(clean_tname, bufnr)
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

local function cached_enum_items(type_name, field_name, value_quoted, bufnr)
  local parent_info = schema_type_info(type_name, bufnr)
  if not parent_info or type(parent_info.inputFields) ~= "table" then return nil end
  local field = vim.iter(parent_info.inputFields):find(function(item) return item.name == field_name end)
  local enum_type = field and field.type
  while enum_type and type(enum_type.name) ~= "string" do
    enum_type = enum_type.ofType
  end
  local enum_name = enum_type and clean_str(enum_type.name)
  if not enum_name then return nil end
  local enum_info = schema_type_info(enum_name, bufnr)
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

local function cached_field_input_items(type_name, field_name, bufnr)
  local parent_info = schema_type_info(type_name, bufnr)
  if not parent_info or type(parent_info.inputFields) ~= "table" then return nil end
  local field = vim.iter(parent_info.inputFields):find(function(item) return item.name == field_name end)
  local field_type_name = field and unwrap_type_name(field.type)
  if not field_type_name then return nil end

  local clean_tname = field_type_name:gsub("[!%[%]]", "")
  local field_type_info = schema_type_info(clean_tname, bufnr)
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
      local f_type_info = clean_ftname and schema_type_info(clean_ftname, bufnr)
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

local function cached_type_names(bufnr)
  local cache = get_schema_types(bufnr)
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

local function selection_field_name(header)
  if type(header) ~= "string" then return nil end
  local alias = header:match("^%s*[_%a][_%w]*%s*:%s*([_%a][_%w]*)")
  return alias or header:match("^%s*([_%a][_%w]*)")
end

-- Resolve an output selection directly from the endpoint-scoped
-- introspection cache. This avoids starting kulala-core merely to traverse a
-- schema which is already present locally, and remains a fallback for a
-- process that is slow or waiting on an external resource.
local function cached_selection_items(context, bufnr)
  if type(context) ~= "table" or context.is_json_variable then return nil end
  local cache = get_schema_types(bufnr)
  if not cache then return nil end

  local operation_kind = type(context.operation) == "string" and context.operation:match("^%s*([_%a][_%w]*)") or nil
  if operation_kind ~= "query" and operation_kind ~= "mutation" and operation_kind ~= "subscription" then
    operation_kind = nil
  end
  local current_type = operation_kind and cache.roots and cache.roots[operation_kind]
  if not current_type and type(context.operation) == "string" then
    current_type = context.operation:match("^%s*fragment%s+[_%w]+%s+on%s+([_%a][_%w]*)")
  end
  if not current_type and operation_kind then
    current_type = operation_kind:sub(1, 1):upper() .. operation_kind:sub(2)
  end
  if not current_type then return nil end

  for _, header in ipairs(context.fields or {}) do
    local type_info = cache.map[current_type]
    if not type_info or type(type_info.fields) ~= "table" then return nil end
    local name = selection_field_name(header)
    local field = name and vim.iter(type_info.fields):find(function(item) return item.name == name end) or nil
    local field_type = field and unwrap_type_name(field.type)
    if not field_type then return nil end
    current_type = field_type:gsub("[!%[%]]", "")
  end

  local type_info = cache.map[current_type]
  if not type_info or type(type_info.fields) ~= "table" then return nil end
  local items = {}
  for _, field in ipairs(type_info.fields) do
    if type(field.name) == "string" and field.name ~= "" and field.name:sub(1, 2) ~= "__" then
      items[#items + 1] = {
        label = field.name,
        detail = unwrap_type_name(field.type),
        documentation = clean_str(field.description),
        insertText = field.name,
      }
    end
  end
  return #items > 0 and items or nil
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
      if type(value) == "string" and value:match("^https?://") then
        has_url = true
        break
      end
    end
  end
  if not has_url and env_ok then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
      local key = line:match("GRAPHQL%s+{{([^}]+)}}")
      if key and type(env[key]) == "string" and vim.trim(env[key]) ~= "" then
        has_url = true
        break
      end
    end
  end
  if not has_url then
    local process_url = vim.fn.getenv("URL")
    has_url = type(process_url) == "string" and process_url:match("^https?://") ~= nil
  end
  add(has_url, "active environment endpoint", "set a GraphQL URL in http-client.env.json")
  local cursor = vim.api.nvim_win_get_cursor(0)
  add(
    M.is_context(bufnr, cursor[1] - 1, cursor[2]),
    "GraphQL completion context",
    "place cursor inside a query selection"
  )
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

local function contains_position(node, row, col)
  local start_row, start_col, end_row, end_col = node:range()
  if row < start_row or row > end_row then return false end
  if row == start_row and col < start_col then return false end
  if row == end_row and col >= end_col then return false end
  return true
end

local function selection_path_at(bufnr, definition, row, col)
  local fields = {}
  local function descend(selection)
    for child in selection:iter_children() do
      if child:named() and child:type() == "field" then
        local nested = direct_selection(child)
        if nested and contains_position(nested, row, col) then
          local field = header_before_selection(bufnr, child)
          if field and field ~= "" then fields[#fields + 1] = field end
          descend(nested)
          return
        end
      end
    end
  end
  local root = direct_selection(definition)
  if not root or not contains_position(root, row, col) then return fields, false end
  descend(root)
  return fields, true
end

local text_operation_context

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
  local positional_fields, position_in_root = selection_path_at(bufnr, definition, row, col)
  local textual_context = text_operation_context and text_operation_context(bufnr, row, col)
  if textual_context then
    -- Textual brace ancestry is cursor-exact and corrects a Tree-sitter node
    -- which remains attached to the selection immediately before `}`.
    fields = textual_context.fields
  elseif position_in_root and #positional_fields > #fields then
    fields = positional_fields
  end
  return {
    definition = definition,
    fields = fields,
    operation = operation,
    selection = selection,
  }
end

text_operation_context = function(bufnr, row, col)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row + 1, false)
  local operation, operation_line
  for index = #lines, 1, -1 do
    operation = lines[index]:match("^%s*(query.-)%s*{%s*$")
      or lines[index]:match("^%s*(mutation.-)%s*{%s*$")
      or lines[index]:match("^%s*(subscription.-)%s*{%s*$")
    if operation then
      operation_line = index
      break
    end
  end
  if not operation then return nil end

  -- Injection nodes can be unavailable on an empty line even though the
  -- cursor is inside a valid GraphQL selection. Track selection braces from
  -- the operation header as a deterministic fallback. Braces inside quoted
  -- strings, comments, and argument parentheses are ignored.
  local depth, fields = 0, {}
  for index = operation_line, #lines do
    local line = lines[index]
    if index == #lines and type(col) == "number" then line = line:sub(1, col) end
    local parens, quoted, escaped = 0, false, false
    for offset = 1, #line do
      local char = line:sub(offset, offset)
      if quoted then
        if escaped then
          escaped = false
        elseif char == "\\" then
          escaped = true
        elseif char == '"' then
          quoted = false
        end
      elseif char == '"' then
        quoted = true
      elseif char == "#" then
        break
      elseif char == "(" then
        parens = parens + 1
      elseif char == ")" then
        parens = math.max(parens - 1, 0)
      elseif char == "{" and parens == 0 then
        depth = depth + 1
        if depth > 1 then
          local header = vim.trim(line:sub(1, offset - 1))
          local name = selection_field_name(header)
          if name then fields[#fields + 1] = header end
        end
      elseif char == "}" and parens == 0 then
        if depth > 1 then fields[#fields] = nil end
        depth = math.max(depth - 1, 0)
      end
    end
  end
  return { operation = vim.trim(operation), fields = fields }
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

local function resolve_path_type(query_vars, path, bufnr)
  if not path or #path == 0 then return nil end
  local root_var = path[1]
  local current_type = query_vars[root_var]
  if not current_type then return nil end

  for i = 2, #path do
    local field_name = path[i]
    local clean_tname = current_type:gsub("[!%[%]]", "")
    local type_info = schema_type_info(clean_tname, bufnr)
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
  local in_string = false
  local index = 1

  while index <= #text do
    local char = text:sub(index, index)
    if char == '"' then
      local start = index + 1
      local value = {}
      index = start
      local closed = false
      while index <= #text do
        local current = text:sub(index, index)
        if current == "\\" then
          local escaped = text:sub(index + 1, index + 1)
          if escaped ~= "" then value[#value + 1] = escaped end
          index = index + 2
        elseif current == '"' then
          closed = true
          break
        else
          value[#value + 1] = current
          index = index + 1
        end
      end

      if closed then
        local after = index + 1
        while after <= #text and text:sub(after, after):match("%s") do
          after = after + 1
        end
        if text:sub(after, after) == ":" then
          pending_key = table.concat(value)
        else
          pending_key = nil
        end
        index = after
      else
        in_string = true
        index = #text + 1
      end
    elseif char == "{" then
      stack[#stack + 1] = { key = pending_key, kind = "object" }
      pending_key = nil
      index = index + 1
    elseif char == "[" then
      stack[#stack + 1] = { key = pending_key, kind = "array" }
      pending_key = nil
      index = index + 1
    elseif char == "}" or char == "]" then
      table.remove(stack)
      pending_key = nil
      index = index + 1
    elseif char == "," then
      pending_key = nil
      index = index + 1
    else
      index = index + 1
    end
  end

  local path = {}
  for _, frame in ipairs(stack) do
    local key = frame.key
    if key and key ~= "" then path[#path + 1] = key end
  end
  local container_kind = stack[#stack] and stack[#stack].kind or nil
  return path, container_kind, in_string
end

local function variable_context(bufnr, row, col)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text = table.concat(lines, "\n")

  local query_vars = {}
  local query_vars_list = {}
  local first_var, first_typ
  for v_name, t_name in text:gmatch("%$(%w+)%s*:%s*([%w_%[%]!]+)") do
    if not first_var then
      first_var, first_typ = v_name, t_name
    end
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
    if line_idx == row + 1 then line_str = line_str:sub(1, col or #line_str) end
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

  local json_path, container_kind, json_string_open = active_json_path(prefix_str)

  local line = (vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false) or {})[1] or ""
  local line_prefix = line:sub(1, col or #line)
  local key_before_colon, value_prefix = line_prefix:match('.*"([_%w]+)"%s*:%s*([^,{}]*)$')
  local input_field = nil
  if key_before_colon and not query_vars[key_before_colon] then input_field = key_before_colon end

  local probe_path = json_path
  local is_array_value = container_kind == "array" and #json_path > 0
  if is_array_value then
    input_field = json_path[#json_path]
    probe_path = vim.list_slice(json_path, 1, #json_path - 1)
  end

  local target_type = resolve_path_type(query_vars, probe_path, bufnr) or first_typ

  return {
    variable = json_path[1] or first_var,
    type_name = target_type or first_typ,
    root_type_name = first_typ,
    json_path = json_path,
    probe_path = probe_path,
    query_vars_list = query_vars_list,
    query_vars = query_vars,
    field = field or "query",
    argument = argument or "filter",
    input_field = input_field,
    value_quoted = (value_prefix and value_prefix:match('^%s*"') ~= nil) or (is_array_value and json_string_open),
    is_array_value = is_array_value,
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
  local path = context.probe_path or context.json_path or {}
  local nested_depth = math.max(#path - 1, 0)
  for index = 2, #path do
    lines[#lines + 1] = string.rep("  ", index - 1) .. path[index] .. ": {"
  end

  local value_indent = string.rep("  ", nested_depth + 1)
  local probe_field = context.input_field
  if probe_field then
    local value_prefix = probe_field .. (context.is_array_value and ": [ " or ": ")
    lines[#lines + 1] = value_indent .. value_prefix .. (context.is_array_value and "]" or "")
    local position = { line = #lines - 1, character = #value_indent + #value_prefix }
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

  local context = operation_context(bufnr, row, col) or text_operation_context(bufnr, row, col)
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

local function cached_variable_items(context, bufnr)
  if not context or not context.is_json_variable or not context.type_name then return nil end

  if context.input_field then
    local items = cached_enum_items(context.type_name, context.input_field, context.value_quoted, bufnr)
    if not items or #items == 0 then items = cached_field_input_items(context.type_name, context.input_field, bufnr) end
    -- A scalar which is neither an enum nor an input object has no confident
    -- cache-backed value completion. Let kulala-core handle that case instead
    -- of returning unrelated sibling input keys.
    return items and #items > 0 and items or nil
  end

  if context.json_depth and context.json_depth <= 1 then
    local items = {}
    for _, item in ipairs(context.query_vars_list or { { variable = context.variable, type_name = context.type_name } }) do
      local quoted_var = '"' .. item.variable .. '"'
      local clean_tname = item.type_name:gsub("[!%[%]]", "")
      local type_info = schema_type_info(clean_tname, bufnr)
      local is_object = type_info and type_info.kind == "INPUT_OBJECT"
      local snippet = is_object and ('"%s": {\n  $0\n}'):format(item.variable) or ('"%s": $0'):format(item.variable)
      items[#items + 1] = {
        label = quoted_var,
        detail = item.type_name,
        insertText = snippet,
        insertTextFormat = 2,
      }
    end
    return #items > 0 and items or nil
  end

  local items = cached_input_items(context.type_name, bufnr)
  return items and #items > 0 and items or nil
end

---@param bufnr integer
---@param row integer
---@param col integer
---@param callback fun(items: table[]|nil)
---@return function cancel
function M.cached_request(bufnr, row, col, callback)
  local _, _, context = M.build_probe(bufnr, row, col)
  local endpoint = active_endpoint(bufnr)
  local cancelled = false

  local function finish()
    if cancelled then return end
    if not vim.api.nvim_buf_is_valid(bufnr) or active_endpoint(bufnr) ~= endpoint then
      callback(nil)
      return
    end
    if context.is_json_variable then
      callback(cached_variable_items(context, bufnr))
    elseif context.is_header then
      -- A variable definition such as `$input: ` needs named GraphQL types,
      -- not fields from the operation's root selection. Returning root fields
      -- here makes the async provider stop before kulala-core can enrich the
      -- header with type names.
      callback(cached_type_names(bufnr))
    else
      callback(cached_selection_items(context, bufnr))
    end
  end

  if not context or not endpoint then
    callback(nil)
  elseif schema_needs_refresh(endpoint) then
    load_schema_async(bufnr, finish)
  else
    finish()
  end

  return function() cancelled = true end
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
  local request_endpoint = active_endpoint(bufnr)
  local function source_is_current()
    return vim.api.nvim_buf_is_valid(bufnr) and active_endpoint(bufnr) == request_endpoint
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
  local function finish_response(error, response)
    if completed then return end
    completed = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if not error and response and context then
      if context.is_json_variable and context.type_name then
        local input_items = cached_variable_items(context, bufnr)
        -- Keep enum/value items returned by kulala-core when the local SQLite
        -- schema is unavailable. The old fallback replaced them with input
        -- field names, which made enum completion silently disappear.
        if
          context.input_field
          and (not input_items or #input_items == 0)
          and response.items
          and #response.items > 0
        then
          input_items = normalize_value_items(response.items, context.value_quoted)
        end
        if input_items and #input_items > 0 then response.items = input_items end
      elseif context.is_header then
        local type_items = cached_type_names(bufnr)
        if type_items and #type_items > 0 then response.items = vim.list_extend(type_items, response.items or {}) end
      end
    end
    callback(error, response)
    cleanup(scratch)
  end

  local function finish(error, response)
    if completed then return end
    if not source_is_current() then
      finish_response("GraphQL completion source changed")
      return
    end
    local endpoint = active_endpoint(bufnr)
    if not error and response and endpoint and schema_needs_refresh(endpoint) then
      -- The schema load is endpoint-scoped and asynchronous. Coalescing in
      -- load_schema_async keeps completion responsive while still allowing
      -- schema-backed enum/input enrichment on the first request.
      load_schema_async(bufnr, function() finish_response(error, response) end)
      return
    end
    finish_response(error, response)
  end

  local success, request_id = client:request("textDocument/completion", {
    textDocument = { uri = vim.uri_from_bufnr(scratch) },
    position = position,
    context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
  }, finish, bufnr)

  if not success and not completed then
    finish("GraphQL completion request failed")
  elseif not completed then
    timer = vim.defer_fn(function() finish("GraphQL completion request timed out") end, 5000)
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
      if type(item.documentation) ~= "string" and type(item.documentation) ~= "table" then item.documentation = nil end

      items[#items + 1] = item
    end
  end
  return items
end

local function textual_field_name(bufnr, row, col)
  local op_start, op_end = query_operation_end_line(bufnr, row)
  if not op_start or not op_end or row + 1 < op_start or row + 1 > op_end then return nil end
  local line = (vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false) or {})[1] or ""
  local keyword = line:match("^%s*([_%a][_%w]*)")
  if keyword == "query" or keyword == "mutation" or keyword == "subscription" or keyword == "fragment" then
    return nil
  end

  local leading = line:match("^(%s*)") or ""
  local first = line:match("^%s*([_%a][_%w]*)")
  if not first then return nil end
  local first_start = #leading + 1
  local first_end = first_start + #first - 1
  local remainder = line:sub(first_end + 1)
  local separator, actual = remainder:match("^(%s*:%s*)([_%a][_%w]*)")
  local actual_start = separator and (first_end + #separator + 1) or nil
  local actual_end = actual_start and (actual_start + #actual - 1) or nil
  local function cursor_on(start_col, end_col) return start_col and col >= start_col - 1 and col < end_col end
  if actual and (cursor_on(first_start, first_end) or cursor_on(actual_start, actual_end)) then return actual end
  if not actual and cursor_on(first_start, first_end) then return first end
end

local function field_name(bufnr, row, col)
  -- Completion positions sit between characters, but a normal-mode hover
  -- cursor sits on a character. Query Tree-sitter at the exact column here;
  -- using node_at() would subtract one and sample indentation at the first
  -- character of a field.
  pcall(function()
    local parser = vim.treesitter.get_parser(bufnr)
    parser:parse()
  end)
  local ok, node = pcall(vim.treesitter.get_node, {
    bufnr = bufnr,
    pos = { row, col },
    ignore_injections = false,
  })
  local field = ok and ancestor(node, { field = true }) or nil
  if field then
    local text = vim.trim(vim.treesitter.get_node_text(field, bufnr))
    local alias = text:match("^[_%a][_%w]*%s*:%s*([_%a][_%w]*)")
    local name = alias or text:match("^([_%a][_%w]*)")
    if name then return name end
  end
  return textual_field_name(bufnr, row, col)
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
  local direct = schema_type_info(word, bufnr)
  if direct then return format_type_hover(direct) end

  -- 2. Variable name match
  if var and (word == var or word == "$" .. var) then
    local var_type_info = schema_type_info(typ, bufnr)
    local h = format_type_hover(var_type_info) or {}
    table.insert(h, 1, ("## Variable `$%s`"):format(var))
    table.insert(h, 2, "")
    return h
  end

  -- 3. Input field match on variable type
  if typ then
    local var_type_info = schema_type_info(typ, bufnr)
    if var_type_info and type(var_type_info.inputFields) == "table" then
      for _, f in ipairs(var_type_info.inputFields) do
        if f.name == word then
          local field_type_name = unwrap_type_name(f.type)
          local base_type_name = field_type_name and field_type_name:gsub("[!%[%]]", "")
          local field_type_info = base_type_name and schema_type_info(base_type_name, bufnr)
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
    local var_type_info = schema_type_info(typ, bufnr)
    if var_type_info and type(var_type_info.inputFields) == "table" then
      for _, f in ipairs(var_type_info.inputFields) do
        local field_type_name = f.type and (f.type.name or (f.type.ofType and f.type.ofType.name))
        local field_type_info = field_type_name and schema_type_info(field_type_name, bufnr)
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

  local endpoint = active_endpoint(bufnr)
  if endpoint and schema_needs_refresh(endpoint) then
    load_schema_async(bufnr, function()
      if
        vim.api.nvim_buf_is_valid(bufnr)
        and vim.api.nvim_get_current_buf() == bufnr
        and vim.deep_equal(vim.api.nvim_win_get_cursor(0), cursor)
      then
        M.hover()
      end
    end)
    return
  end

  local hover_lines = schema_hover_lines(bufnr, row, col)
  if hover_lines and #hover_lines > 0 then
    require("core.hover").open_floating_preview(hover_lines, "markdown", {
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

  local function cursor_is_current()
    return vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_get_current_buf() == bufnr
      and vim.deep_equal(vim.api.nvim_win_get_cursor(0), cursor)
  end

  local function show_match(match)
    if not match or not cursor_is_current() then return false end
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
    require("core.hover").open_floating_preview(lines, "markdown", {
      border = "rounded",
      close_events = { "CursorMoved", "CursorMovedI", "BufHidden", "InsertCharPre" },
      focusable = false,
    })
    return true
  end

  local function fallback_to_lsp()
    if not cursor_is_current() then return end
    M.request(bufnr, row, col, function(error, response)
      if not cursor_is_current() then return end
      if error then
        require("core.notify").notify("kulala_hover_failed", tostring(error))
        return
      end
      local match = vim.iter(M.items(response)):find(function(item) return item.label == name end)
      if show_match(match) then return end
      require("core.notify").notify("kulala_hover_empty", name)
    end)
  end

  M.cached_request(bufnr, row, col, function(items)
    if not cursor_is_current() then return end
    local match = vim.iter(items or {}):find(function(item) return item.label == name end)
    if show_match(match) then return end
    fallback_to_lsp()
  end)
end

-- Kulala owns the schema download action, so expose a narrow User event for
-- other config modules (and future integrations) to invalidate one endpoint
-- without making completion/hover poll or clear unrelated endpoint caches.
local schema_event_registered = false
local function register_schema_update_event()
  if schema_event_registered then return end
  local ok = pcall(vim.api.nvim_create_autocmd, "User", {
    pattern = "KulalaGraphQLSchemaUpdated",
    callback = function(args)
      local data = type(args.data) == "table" and args.data or {}
      M.invalidate_endpoint(data.host or data.endpoint)
    end,
  })
  schema_event_registered = ok
end

register_schema_update_event()

M._test = {
  field_name = field_name,
  operation_context = operation_context,
  active_endpoint = active_endpoint,
  schema_types = get_schema_types,
  schema_type_info = schema_type_info,
  load_schema_async = load_schema_async,
  schema_needs_refresh = schema_needs_refresh,
  schema_file_revision = schema_file_revision,
  schema_ttl_ms = schema_ttl_ms,
  invalidate_endpoint = M.invalidate_endpoint,
}

return M
