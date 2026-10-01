-- lua/plugins/hurl/hover.lua
-- Rich hover documentation for Hurl: template variables, GraphQL schemas, and Hurl language elements.

local M = {}

local core_hover = require("core.hover")
local is_nil = function(val) return val == nil or val == vim.NIL end
local function safe_str(val)
  if type(val) == "string" and val ~= "" then
    return val
  end
  return nil
end

local HURL_DOCS = {
  sections = {
    ["[Asserts]"] = {
      title = "# [Asserts]",
      desc = "Specifies assertions to test against the HTTP response. The entry fails if any assertion fails.",
      example = "```hurl\n[Asserts]\nstatus == 200\nheader \"Content-Type\" contains \"application/json\"\njsonpath \"$.success\" == true\njsonpath \"$.items\" count > 0\nduration < 1000\n```",
    },
    ["[Captures]"] = {
      title = "# [Captures]",
      desc = "Extracts values from the HTTP response to store into variables for subsequent requests in the file.",
      example = "```hurl\n[Captures]\ntoken: jsonpath \"$.access_token\"\nuser_id: header \"X-User-Id\"\n```",
    },
    ["[Options]"] = {
      title = "# [Options]",
      desc = "Configures execution options for this specific HTTP request entry.",
      example = "```hurl\n[Options]\nlocation: true\ninsecure: true\nretry: 3\nvariable: host=example.com\n```",
    },
    ["[QueryStringParams]"] = {
      title = "# [QueryStringParams]",
      desc = "Appends query string parameters to the request URL (URL-encoded).",
      example = "```hurl\nGET https://api.example.com/users\n[QueryStringParams]\npage: 1\nlimit: 20\nsearch: John Doe\n```",
    },
    ["[FormParams]"] = {
      title = "# [FormParams]",
      desc = "Sends form parameters with `Content-Type: application/x-www-form-urlencoded`.",
      example = "```hurl\nPOST https://api.example.com/login\n[FormParams]\nusername: user@example.com\npassword: secretPassword\n```",
    },
    ["[MultipartFormData]"] = {
      title = "# [MultipartFormData]",
      desc = "Sends multipart form data (`Content-Type: multipart/form-data`) including file uploads.",
      example = "```hurl\nPOST https://api.example.com/upload\n[MultipartFormData]\nfile: file,photo.jpg; image/jpeg\ndescription: User Avatar\n```",
    },
    ["[Cookies]"] = {
      title = "# [Cookies]",
      desc = "Sets cookies sent with the HTTP request.",
      example = "```hurl\nGET https://api.example.com/profile\n[Cookies]\nsession_id: abc123xyz\n```",
    },
    ["[Headers]"] = {
      title = "# [Headers]",
      desc = "Specifies HTTP headers for the request or expected in the response.",
      example = "```hurl\nGET https://api.example.com/data\n[Headers]\nAuthorization: Bearer {{token}}\nAccept: application/json\n```",
    },
    ["[BasicAuth]"] = {
      title = "# [BasicAuth]",
      desc = "Sends HTTP Basic Authentication credentials (`Authorization: Basic ...`).",
      example = "```hurl\nGET https://api.example.com/protected\n[BasicAuth]\nadmin: secret123\n```",
    },
  },
  predicates = {
    jsonpath = {
      title = "# jsonpath",
      desc = "Extracts values from a JSON response body using standard JSONPath expressions.",
      example = "```hurl\njsonpath \"$.id\" == 100\njsonpath \"$.users[*].name\" includes \"Alice\"\n```",
    },
    xpath = {
      title = "# xpath",
      desc = "Extracts values from XML or HTML response body using XPath expressions.",
      example = "```hurl\nxpath \"string(//title)\" == \"Home\"\n```",
    },
    header = {
      title = "# header",
      desc = "Queries an HTTP response header by name.",
      example = "```hurl\nheader \"Content-Type\" contains \"application/json\"\n```",
    },
    status = {
      title = "# status",
      desc = "Asserts the HTTP response status code.",
      example = "```hurl\nstatus == 200\nstatus != 404\n```",
    },
    duration = {
      title = "# duration",
      desc = "Asserts the total response time in milliseconds.",
      example = "```hurl\nduration < 1000\n```",
    },
    bytes = {
      title = "# bytes",
      desc = "Queries the raw binary response body.",
      example = "```hurl\nbytes count == 1024\n```",
    },
    sha256 = {
      title = "# sha256",
      desc = "Computes the SHA-256 hash of the response body as a hexadecimal string.",
      example = "```hurl\nsha256 == \"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\"\n```",
    },
    md5 = {
      title = "# md5",
      desc = "Computes the MD5 hash of the response body as a hexadecimal string.",
      example = "```hurl\nmd5 == \"d41d8cd98f00b204e9800998ecf8427e\"\n```",
    },
    regex = {
      title = "# regex",
      desc = "Extracts a substring from the response body using a regular expression.",
      example = "```hurl\nregex \"Hello (\\\\w+)\" == \"World\"\n```",
    },
    variable = {
      title = "# variable",
      desc = "Defines a local variable within `[Options]` for this entry.",
      example = "```hurl\n[Options]\nvariable: host=example.com\n```",
    },
    equals = {
      title = "# equals / ==",
      desc = "Asserts that the query result equals the expected value.",
      example = "```hurl\njsonpath \"$.name\" equals \"Alice\"\nstatus == 200\n```",
    },
    contains = {
      title = "# contains",
      desc = "Asserts that the string or collection contains the given substring or item.",
      example = "```hurl\nheader \"Content-Type\" contains \"json\"\n```",
    },
    startsWith = {
      title = "# startsWith",
      desc = "Asserts that the string starts with the given prefix.",
      example = "```hurl\njsonpath \"$.url\" startsWith \"https://\"\n```",
    },
    endsWith = {
      title = "# endsWith",
      desc = "Asserts that the string ends with the given suffix.",
      example = "```hurl\njsonpath \"$.filename\" endsWith \".png\"\n```",
    },
    matches = {
      title = "# matches",
      desc = "Asserts that the string matches the specified regular expression.",
      example = "```hurl\njsonpath \"$.email\" matches \"^[^@]+@[^@]+$\"\n```",
    },
    includes = {
      title = "# includes",
      desc = "Asserts that an array or collection includes the specified element.",
      example = "```hurl\njsonpath \"$.roles\" includes \"admin\"\n```",
    },
    exists = {
      title = "# exists",
      desc = "Asserts that the queried value exists (is not null or undefined).",
      example = "```hurl\njsonpath \"$.data\" exists\n```",
    },
    count = {
      title = "# count",
      desc = "Asserts the count (length) of elements in a list or collection.",
      example = "```hurl\njsonpath \"$.items\" count >= 5\n```",
    },
  },
  methods = {
    GET = {
      title = "# GET",
      desc = "Retrieves data from the specified resource. Requests should only retrieve data and have no other effect (safe and idempotent).",
    },
    POST = {
      title = "# POST",
      desc = "Submits an entity to the specified resource, often causing a change in state or side effects on the server.",
    },
    PUT = {
      title = "# PUT",
      desc = "Replaces all current representations of the target resource with the request payload (idempotent).",
    },
    DELETE = {
      title = "# DELETE",
      desc = "Deletes the specified resource (idempotent).",
    },
    PATCH = {
      title = "# PATCH",
      desc = "Applies partial modifications to a resource.",
    },
    HEAD = {
      title = "# HEAD",
      desc = "Asks for a response identical to a GET request, but without the response body.",
    },
    OPTIONS = {
      title = "# OPTIONS",
      desc = "Describes the communication options for the target resource.",
    },
  },
}

local GQL_KEYWORDS = {
  query = {
    title = "# query",
    desc = "A GraphQL operation to read or fetch data (read-only, side-effect-free operation).",
    example = "```graphql\nquery GetUser($id: ID!) {\n  user(id: $id) {\n    name\n  }\n}\n```",
  },
  mutation = {
    title = "# mutation",
    desc = "A GraphQL operation that modifies server-side data (creates, updates, or deletes).",
    example = "```graphql\nmutation CreateUser($name: String!) {\n  createUser(name: $name) {\n    id\n  }\n}\n```",
  },
  subscription = {
    title = "# subscription",
    desc = "A GraphQL operation that establishes a persistent connection to stream real-time events.",
    example = "```graphql\nsubscription OnMessage {\n  messageAdded {\n    id\n    text\n  }\n}\n```",
  },
  fragment = {
    title = "# fragment",
    desc = "A reusable unit of field selections that can be included in multiple queries and mutations.",
    example = "```graphql\nfragment UserFields on User {\n  id\n  name\n  email\n}\n```",
  },
  on = {
    title = "# on",
    desc = "Type condition specifying the target type for inline fragments (`... on TypeName`).",
    example = "```graphql\n... on AdminUser {\n  permissions\n}\n```",
  },
  variables = {
    title = "# variables",
    desc = "Hurl native variables block for supplying JSON arguments to GraphQL operations.",
    example = "```graphql\nvariables {\n  \"input\": {\n    \"title\": \"Post Title\"\n  }\n}\n```",
  },
  ["true"] = { title = "# true", desc = "Boolean literal true value." },
  ["false"] = { title = "# false", desc = "Boolean literal false value." },
  ["null"] = { title = "# null", desc = "Literal null (empty/unspecified) value." },
}

---Extract symbol under cursor.
---@param line string
---@param col integer 0-indexed column
---@return { kind: "hurl_var"|"hurl_section"|"gql_var"|"string"|"word", name: string, raw?: string }|nil
function M.get_symbol_at_cursor(line, col)
  if not line or line == "" then return nil end
  local idx = col + 1

  -- 1. Check {{...}} around cursor
  local start_pos = 1
  while true do
    local s, e = line:find("{{.-}}", start_pos)
    if not s then break end
    if idx >= s and idx <= e then
      local inner = line:sub(s + 2, e - 2):match("^%s*(.-)%s*$")
      return { kind = "hurl_var", name = inner, raw = line:sub(s, e) }
    end
    start_pos = e + 1
  end

  -- 2. Check [...] section around cursor
  local sec_s, sec_e = line:find("%[[%w_]+%]")
  while sec_s do
    if idx >= sec_s and idx <= sec_e then
      return { kind = "hurl_section", name = line:sub(sec_s, sec_e) }
    end
    sec_s, sec_e = line:find("%[[%w_]+%]", sec_e + 1)
  end

  -- 3. Check $var
  local v_start = 1
  while true do
    local s, e = line:find("%$[%w_]+", v_start)
    if not s then break end
    if idx >= s and idx <= e then
      return { kind = "gql_var", name = line:sub(s + 1, e), raw = line:sub(s, e) }
    end
    v_start = e + 1
  end

  -- 4. Check quoted string "foo"
  local q_start = 1
  while true do
    local s, e = line:find('"[^"]*"', q_start)
    if not s then break end
    if idx >= s and idx <= e then
      return { kind = "string", name = line:sub(s + 1, e - 1), raw = line:sub(s, e) }
    end
    q_start = e + 1
  end

  -- 5. Check word under cursor
  local char = line:sub(idx, idx)
  if char:match("[%w_%-]") then
    local left = idx
    while left > 1 and line:sub(left - 1, left - 1):match("[%w_%-]") do
      left = left - 1
    end
    local right = idx
    while right < #line and line:sub(right + 1, right + 1):match("[%w_%-]") do
      right = right + 1
    end
    local word = line:sub(left, right)
    return { kind = "word", name = word }
  end

  return nil
end

---Check if cursor is inside a GraphQL code block.
---@param lines string[]
---@param cursor_row integer 1-indexed line
---@return boolean in_block
---@return integer|nil start_row
---@return integer|nil end_row
---@return string[] block_lines
local function detect_graphql_block(lines, cursor_row)
  local in_block = false
  local start_row = nil
  local end_row = nil
  local block_lines = {}

  for i, l in ipairs(lines) do
    if l:match("^%s*```graphql") then
      in_block = true
      start_row = i
      block_lines = {}
    elseif l:match("^%s*```") and in_block then
      if cursor_row >= start_row and cursor_row <= i then
        end_row = i
        return true, start_row, end_row, block_lines
      end
      in_block = false
      start_row = nil
      block_lines = {}
    elseif in_block then
      block_lines[#block_lines + 1] = l
    end
  end

  if in_block and start_row and cursor_row >= start_row then
    return true, start_row, #lines, block_lines
  end

  return false, nil, nil, {}
end

M.detect_graphql_block = detect_graphql_block


---Resolve Hurl variable from active environment inheritance chain and buffer captures.
---@param bufnr integer
---@param var_name string
---@return string[] markdown_lines
function M.resolve_hurl_variable(bufnr, var_name)
  local env_mod = require("plugins.hurl.environment")
  local chain = env_mod.chain(bufnr)
  local root = env_mod.project_root(bufnr)
  local active_env = env_mod.get(bufnr) or "default"

  local env_defs = {}
  local active_val = nil
  local active_source = nil

  for _, file in ipairs(chain) do
    if vim.fn.filereadable(file) == 1 then
      for _, line in ipairs(vim.fn.readfile(file)) do
        local clean = line:gsub("^%s*export%s+", "")
        local k, v = clean:match("^%s*([%w_]+)%s*[:=]%s*(.-)%s*$")
        if k == var_name then
          v = v:gsub('^["\']', ''):gsub('["\']$', '')
          env_defs[#env_defs + 1] = { file = file, value = v }
          active_val = v
          active_source = file
        end
      end
    end
  end

  -- Also scan buffer for [Captures]
  local captured_info = nil
  local option_var = nil
  local buffer_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local in_captures = false
  for idx, l in ipairs(buffer_lines) do
    if l:match("^%s*%[Captures%]") then
      in_captures = true
    elseif l:match("^%s*%[") then
      in_captures = false
    elseif in_captures then
      local cap_k, cap_v = l:match("^%s*([%w_]+)%s*:%s*(.-)%s*$")
      if cap_k == var_name then
        captured_info = { line = idx, expr = cap_v }
      end
    else
      local opt_k, opt_v = l:match("^%s*variable%s*[:=]%s*([%w_]+)%s*=%s*(.-)%s*$")
      if opt_k == var_name then
        option_var = { line = idx, value = opt_v }
      end
    end
  end

  local all_vars = env_mod.get_all_variables(bufnr)
  local var_info = all_vars[var_name]
  local is_secret = var_info and var_info.is_secret or false
  local is_masked = is_secret and env_mod.is_secret_masked()

  local lines = {}
  lines[#lines + 1] = "# `{{" .. var_name .. "}}`" .. (is_secret and " `[SECRET]`" or "")
  lines[#lines + 1] = ""

  if active_val then
    local display_val = is_masked and env_mod.mask_value(active_val) or active_val
    lines[#lines + 1] = "**Value**: `" .. display_val .. "`" .. (is_masked and " *(masked)*" or "")
    local rel_source = vim.fs.relpath(root, active_source) or vim.fs.basename(active_source)
    lines[#lines + 1] = "**Source**: `" .. rel_source .. "`"
    lines[#lines + 1] = "**Active Environment**: `" .. active_env .. "`"

    if #env_defs > 1 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "---"
      lines[#lines + 1] = "### Environment Inheritance"
      for i, d in ipairs(env_defs) do
        local rel = vim.fs.relpath(root, d.file) or vim.fs.basename(d.file)
        local status = (i == #env_defs) and "*(active)*" or "*(overridden)*"
        local d_val = is_masked and env_mod.mask_value(d.value) or d.value
        lines[#lines + 1] = "- `" .. rel .. "`: `" .. d_val .. "` " .. status
      end
    end
  elseif option_var then
    local display_val = is_masked and env_mod.mask_value(option_var.value) or option_var.value
    lines[#lines + 1] = "**Type**: `[Options]` Variable"
    lines[#lines + 1] = "**Value**: `" .. display_val .. "` (line " .. option_var.line .. ")" .. (is_masked and " *(masked)*" or "")
  elseif captured_info then
    local display_expr = is_masked and env_mod.mask_value(captured_info.expr) or captured_info.expr
    lines[#lines + 1] = "**Type**: `[Captures]` Variable"
    lines[#lines + 1] = "**Capture Query**: `" .. display_expr .. "` (line " .. captured_info.line .. ")" .. (is_masked and " *(masked)*" or "")
  else
    lines[#lines + 1] = "*(Variable is not defined in active environment or [Captures])*  "
    lines[#lines + 1] = "**Active Environment**: `" .. active_env .. "`"
  end

  if is_secret then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "> [!NOTE] Marked as secret with `# @secret`"
    if is_masked then
      lines[#lines + 1] = "> Run `:HurlToggleSecrets` (or `<leader>hp`) to reveal plain text value."
    end
  end

  if captured_info and active_val then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "---"
    local cap_display = is_masked and env_mod.mask_value(captured_info.expr) or captured_info.expr
    lines[#lines + 1] = "**Also Captured in Buffer**: line " .. captured_info.line .. " (`" .. cap_display .. "`)"
  end

  return lines
end

---Format type signature and subfields for an Object or InputObject.
---@param type_def table
---@param schema table
---@return string[]
local function format_type_def_docs(type_def, schema)
  local schema_mod = require("plugins.hurl.graphql.schema")
  local lines = {}
  local kind_label = type_def.kind == "INPUT_OBJECT" and "Input Object" or (type_def.kind == "OBJECT" and "Object Type" or type_def.kind)
  lines[#lines + 1] = "*" .. kind_label .. "*"

  local type_desc = safe_str(type_def.description)
  if type_desc then
    lines[#lines + 1] = ""
    lines[#lines + 1] = type_desc
  end

  if type_def.kind == "INPUT_OBJECT" and type_def.inputFields and #type_def.inputFields > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "#### Input Fields:"
    for _, inf in ipairs(type_def.inputFields) do
      local inf_desc = safe_str(inf.description)
      local desc = inf_desc and (" — " .. inf_desc) or ""
      lines[#lines + 1] = "- `" .. inf.name .. "`: `" .. schema_mod.format_type(inf.type) .. "`" .. desc
    end
  elseif type_def.kind == "OBJECT" and type_def.fields and #type_def.fields > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "#### Fields:"
    for _, f in ipairs(type_def.fields) do
      local f_desc = safe_str(f.description)
      local desc = f_desc and (" — " .. f_desc) or ""
      lines[#lines + 1] = "- `" .. f.name .. "`: `" .. schema_mod.format_type(f.type) .. "`" .. desc
    end
  elseif type_def.kind == "ENUM" and type_def.enumValues and #type_def.enumValues > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "#### Enum Values:"
    for _, ev in ipairs(type_def.enumValues) do
      local ev_desc = safe_str(ev.description)
      local desc = ev_desc and (" — " .. ev_desc) or ""
      lines[#lines + 1] = "- `" .. ev.name .. "`" .. desc
    end
  end

  return lines
end

---Resolve hover documentation inside a GraphQL block.
---@param bufnr integer
---@param schema table|nil
---@param block_lines string[]
---@param cursor_row_in_block integer
---@param cursor_col integer
---@param symbol { kind: string, name: string, raw?: string }
---@return string[]|nil
function M.resolve_graphql_hover(bufnr, schema, block_lines, cursor_row_in_block, cursor_col, symbol)
  local schema_mod = require("plugins.hurl.graphql.schema")
  local sym_name = symbol.name

  -- Check if symbol is a GraphQL keyword
  if GQL_KEYWORDS[sym_name] then
    local kw = GQL_KEYWORDS[sym_name]
    local lines = { kw.title, "", kw.desc }
    if kw.example then
      lines[#lines + 1] = ""
      lines[#lines + 1] = kw.example
    end
    return lines
  end

  if not schema then
    return nil
  end

  -- Prepare text slices for context analysis
  local lines_up_to_cursor = {}
  for i = 1, math.min(cursor_row_in_block, #block_lines) do
    if i == cursor_row_in_block then
      local cur_line = block_lines[i] or ""
      local limit = math.min(#cur_line, cursor_col + #sym_name + 1)
      lines_up_to_cursor[#lines_up_to_cursor + 1] = cur_line:sub(1, limit)
    else
      lines_up_to_cursor[#lines_up_to_cursor + 1] = block_lines[i]
    end
  end

  local text_up_to_cursor = table.concat(lines_up_to_cursor, "\n")
  local ctx = schema_mod.resolve_cursor_context(text_up_to_cursor, schema)

  -- Also scan full block to discover all declared operation variables
  local full_block_text = table.concat(block_lines, "\n")
  local full_ctx = schema_mod.resolve_cursor_context(full_block_text, schema)
  local op_variables = vim.tbl_extend("force", ctx.op_variables or {}, full_ctx.op_variables or {})

  -- 1. Check if symbol is an operation name (e.g. "DoCreatePost" in "mutation DoCreatePost(...)")
  for _, bl in ipairs(block_lines) do
    local op_kw, op_name = bl:match("^%s*(%a+)%s+([%w_]+)")
    if (op_kw == "mutation" or op_kw == "query" or op_kw == "subscription") and op_name == sym_name then
      local lines = {}
      lines[#lines + 1] = "# `" .. op_kw .. " " .. op_name .. "`"

      lines[#lines + 1] = ""
      lines[#lines + 1] = "*GraphQL " .. op_kw:sub(1, 1):upper() .. op_kw:sub(2) .. " Operation*"
      if op_variables and vim.tbl_count(op_variables) > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "### Declared Variables:"
        for var_name, var_info in pairs(op_variables) do
          local v_type = var_info.raw_type or var_info.type_name or "Any"
          lines[#lines + 1] = "- `$" .. var_name .. "`: `" .. v_type .. "`"
        end
      end
      return lines
    end
  end

  -- 2. Operation variable: $var or inside variables block or cursor on variable declaration
  if symbol.kind == "gql_var" or (op_variables[sym_name] and ctx.context ~= "args") then
    local var_info = op_variables[sym_name]
    local type_name = var_info and (var_info.raw_type or var_info.type_name) or "Any"
    local lines = {}
    lines[#lines + 1] = "# `$" .. sym_name .. ": " .. type_name .. "`"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "*GraphQL Operation Variable*"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "**Type**: `" .. type_name .. "`"

    local core_type = type_name:gsub("[!%[%]]", "")
    local t = schema.types and schema.types[core_type]
    if t then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "### Type Definition (`" .. core_type .. "`)"
      local type_lines = format_type_def_docs(t, schema)
      for _, tl in ipairs(type_lines) do lines[#lines + 1] = tl end
    end
    return lines
  end


  -- 2. Inside variables { ... } block
  if ctx.context == "variables" then
    local cur_block_line = block_lines[cursor_row_in_block] or ""
    local colon_idx = cur_block_line:find(":")
    local line_field_key = nil
    if colon_idx and cursor_col >= colon_idx then
      line_field_key = cur_block_line:sub(1, colon_idx - 1):match('["\']?([%w_]+)["\']?%s*$')
    end

    -- Check if cursor is on operation variable key (e.g. "input")
    if op_variables[sym_name] or (sym_name == ctx.active_var_name and not line_field_key) then
      local var_key = op_variables[sym_name] and sym_name or ctx.active_var_name
      local var_info = op_variables[var_key]
      if var_info then
        local type_name = var_info.raw_type or var_info.type_name or "Any"
        local lines = {}
        lines[#lines + 1] = "# `$" .. var_key .. ": " .. type_name .. "`"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "*GraphQL Operation Variable*"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Type**: `" .. type_name .. "`"

        local core_type = type_name:gsub("[!%[%]]", "")
        local t = schema.types and schema.types[core_type]
        if t then
          lines[#lines + 1] = ""
          lines[#lines + 1] = "### Type Definition (`" .. core_type .. "`)"
          local type_lines = format_type_def_docs(t, schema)
          for _, tl in ipairs(type_lines) do lines[#lines + 1] = tl end
        end
        return lines
      end
    end

    -- Cursor on input field (key or value position)
    local raw_type_name = ctx.active_input_type
    local active_type_name = raw_type_name and raw_type_name:gsub("[!%[%]]", "")
    local t = active_type_name and schema.types and schema.types[active_type_name]
    if t and t.inputFields then
      local target_name = sym_name
      if line_field_key then
        target_name = line_field_key
      elseif ctx.active_field_name and (ctx.is_value_pos or not t.inputFields[sym_name]) then
        target_name = ctx.active_field_name
      end
      for _, inf in ipairs(t.inputFields) do
        if inf.name == sym_name or inf.name == target_name then
          local lines = {}
          lines[#lines + 1] = "# `" .. active_type_name .. "." .. inf.name .. ": " .. schema_mod.format_type(inf.type) .. "`"
          lines[#lines + 1] = ""
          lines[#lines + 1] = "*Input Field* on `" .. active_type_name .. "`"
          local inf_desc = safe_str(inf.description)
          if inf_desc then
            lines[#lines + 1] = ""
            lines[#lines + 1] = inf_desc
          end
          lines[#lines + 1] = ""
          lines[#lines + 1] = "**Type**: `" .. schema_mod.format_type(inf.type) .. "`"


          local core_in_type = schema_mod.unwrap_type_name(inf.type)
          local in_def = schema.types and schema.types[core_in_type]
          if in_def and in_def.kind == "INPUT_OBJECT" then
            lines[#lines + 1] = ""
            lines[#lines + 1] = "### Type Definition (`" .. core_in_type .. "`)"
            local type_lines = format_type_def_docs(in_def, schema)
            for _, tl in ipairs(type_lines) do lines[#lines + 1] = tl end
          end
          return lines
        end
      end
    end
  end

  -- 3. Arguments context (inside parentheses)
  if ctx.context == "args" then
    if ctx.field_def and ctx.field_def.args then
      for _, a in ipairs(ctx.field_def.args) do
        if a.name == sym_name then
          local lines = {}
          lines[#lines + 1] = "# `(" .. a.name .. ": " .. schema_mod.format_type(a.type) .. ")`"
          lines[#lines + 1] = ""
          lines[#lines + 1] = "*Argument* on `" .. (ctx.field_name or "field") .. "`"
          lines[#lines + 1] = "**Type**: `" .. schema_mod.format_type(a.type) .. "`"
          local a_desc = safe_str(a.description)
          if a_desc then
            lines[#lines + 1] = ""
            lines[#lines + 1] = a_desc
          end
          local core_arg_type = schema_mod.unwrap_type_name(a.type)
          local arg_t = schema.types and schema.types[core_arg_type]
          if arg_t and arg_t.kind == "INPUT_OBJECT" then
            lines[#lines + 1] = ""
            lines[#lines + 1] = "### Input Object (`" .. core_arg_type .. "`)"
            local type_lines = format_type_def_docs(arg_t, schema)
            for _, tl in ipairs(type_lines) do lines[#lines + 1] = tl end
          end
          return lines
        end
      end
    end
  end

  -- 4. Check Query or Mutation operations
  if schema.queries then
    for _, q in ipairs(schema.queries) do
      if q.name == sym_name then
        local lines = {}
        lines[#lines + 1] = "# `query " .. q.name .. (q.formatted_args ~= "" and q.formatted_args or "") .. ": " .. q.return_type .. "`"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "*GraphQL Query*"
        local q_desc = safe_str(q.description)
        if q_desc then
          lines[#lines + 1] = ""
          lines[#lines + 1] = q_desc
        end
        if q.args and #q.args > 0 then
          lines[#lines + 1] = ""
          lines[#lines + 1] = "### Arguments:"
          for _, a in ipairs(q.args) do
            local desc = safe_str(a.description) and (" — " .. safe_str(a.description)) or ""
            lines[#lines + 1] = "- `" .. a.name .. "`: `" .. schema_mod.format_type(a.type) .. "`" .. desc
          end
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Return Type**: `" .. q.return_type .. "`"

        local core_ret_type = q.return_type and q.return_type:gsub("[!%[%]]", "")
        local ret_t = core_ret_type and schema.types and schema.types[core_ret_type]
        if ret_t and ret_t.fields and #ret_t.fields > 0 then
          lines[#lines + 1] = ""
          lines[#lines + 1] = "### Return Type Fields (`" .. core_ret_type .. "`):"
          for _, rf in ipairs(ret_t.fields) do
            local rdesc = safe_str(rf.description) and (" — " .. safe_str(rf.description)) or ""
            lines[#lines + 1] = "- `" .. rf.name .. "`: `" .. schema_mod.format_type(rf.type) .. "`" .. rdesc
          end
        end
        return lines
      end
    end
  end

  if schema.mutations then
    for _, m in ipairs(schema.mutations) do
      if m.name == sym_name then
        local lines = {}
        lines[#lines + 1] = "# `mutation " .. m.name .. (m.formatted_args ~= "" and m.formatted_args or "") .. ": " .. m.return_type .. "`"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "*GraphQL Mutation*"
        local m_desc = safe_str(m.description)
        if m_desc then
          lines[#lines + 1] = ""
          lines[#lines + 1] = m_desc
        end
        if m.args and #m.args > 0 then
          lines[#lines + 1] = ""
          lines[#lines + 1] = "### Arguments:"
          for _, a in ipairs(m.args) do
            local desc = safe_str(a.description) and (" — " .. safe_str(a.description)) or ""
            lines[#lines + 1] = "- `" .. a.name .. "`: `" .. schema_mod.format_type(a.type) .. "`" .. desc
          end
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Return Type**: `" .. m.return_type .. "`"

        local core_ret_type = m.return_type and m.return_type:gsub("[!%[%]]", "")
        local ret_t = core_ret_type and schema.types and schema.types[core_ret_type]
        if ret_t and ret_t.fields and #ret_t.fields > 0 then
          lines[#lines + 1] = ""
          lines[#lines + 1] = "### Return Type Fields (`" .. core_ret_type .. "`):"
          for _, rf in ipairs(ret_t.fields) do
            local rdesc = safe_str(rf.description) and (" — " .. safe_str(rf.description)) or ""
            lines[#lines + 1] = "- `" .. rf.name .. "`: `" .. schema_mod.format_type(rf.type) .. "`" .. rdesc
          end
        end
        return lines
      end
    end
  end


  -- 5. Field on active type in selection
  local active_t_def = ctx.type_def or (ctx.type_name and schema.types and schema.types[ctx.type_name])
  if active_t_def and active_t_def.fields then
    for _, f in ipairs(active_t_def.fields) do
      if f.name == sym_name then
        local display_type_name = ctx.type_name or active_t_def.name
        local lines = {}
        lines[#lines + 1] = "# `" .. display_type_name .. "." .. f.name .. ": " .. schema_mod.format_type(f.type) .. "`"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "*Field* on `" .. display_type_name .. "`"
        local f_desc = safe_str(f.description)
        if f_desc then
          lines[#lines + 1] = ""
          lines[#lines + 1] = f_desc
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Type**: `" .. schema_mod.format_type(f.type) .. "`"
        return lines
      end
    end
  end

  -- 6. Check Named Type in schema
  if schema.types and schema.types[sym_name] then
    local t = schema.types[sym_name]
    local prefix = (t.kind == "INPUT_OBJECT" and "input " or "type ")
    local lines = {}
    lines[#lines + 1] = "# `" .. prefix .. sym_name .. "`"
    lines[#lines + 1] = ""
    local type_lines = format_type_def_docs(t, schema)
    for _, tl in ipairs(type_lines) do lines[#lines + 1] = tl end
    return lines
  end


  return nil
end

---Resolve Hurl native documentation (sections, predicates, HTTP methods).
---@param symbol { kind: string, name: string, raw?: string }
---@return string[]|nil
function M.resolve_hurl_doc(symbol)
  local name = symbol.name

  -- 1. Section
  if symbol.kind == "hurl_section" or HURL_DOCS.sections[name] then
    local s = HURL_DOCS.sections[name]
    if s then
      local lines = { s.title, "", s.desc }
      if s.example then
        lines[#lines + 1] = ""
        lines[#lines + 1] = s.example
      end
      return lines
    end
  end

  -- 2. Predicate / filter
  local pred = HURL_DOCS.predicates[name]
  if pred then
    local lines = { pred.title, "", pred.desc }
    if pred.example then
      lines[#lines + 1] = ""
      lines[#lines + 1] = pred.example
    end
    return lines
  end

  -- 3. HTTP Method
  local method = HURL_DOCS.methods[name:upper()]
  if method then
    return { method.title, "", method.desc }
  end

  return nil
end

---Display hover popup at cursor position with double-K focus and q to close.
---@param bufnr? integer
---@param win? integer
function M.show_hover(bufnr, win)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  win = win or vim.api.nvim_get_current_win()
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end
  if not win or not vim.api.nvim_win_is_valid(win) then return end

  local cursor = vim.api.nvim_win_get_cursor(win)
  local row = cursor[1]
  local col = cursor[2]

  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local symbol = M.get_symbol_at_cursor(line, col)
  if not symbol then return end

  local all_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local in_gql, block_start, block_end, block_lines = detect_graphql_block(all_lines, row)

  local function open_popup(contents, title)
    if not contents or #contents == 0 then return end
    local opts = {
      border = "rounded",
      focus_id = "textDocument/hover",
    }
    if title and title ~= "" then
      opts.title = " " .. title .. " "
      opts.title_pos = "left"
    end
    local float_buf, float_win = core_hover.open_floating_preview(contents, "markdown", opts)
    if float_buf and vim.api.nvim_buf_is_valid(float_buf) then
      vim.keymap.set("n", "q", function()
        core_hover.close(float_win)
      end, { buf = float_buf, silent = true, nowait = true })
      vim.keymap.set("n", "<Esc>", function()
        core_hover.close(float_win)
      end, { buf = float_buf, silent = true, nowait = true })
    end
    return float_buf, float_win
  end

  -- 1. Hurl template variable {{var}} (takes priority even inside graphql block)
  if symbol.kind == "hurl_var" then
    local lines = M.resolve_hurl_variable(bufnr, symbol.name)
    return open_popup(lines, "Hurl Variable")
  end

  -- 2. Inside GraphQL code block
  if in_gql then
    local cursor_row_in_block = row - block_start

    -- Immediately handle GraphQL keywords without waiting for schema download
    if GQL_KEYWORDS[symbol.name] then
      local kw_lines = M.resolve_graphql_hover(bufnr, nil, block_lines, cursor_row_in_block, col, symbol)
      if kw_lines then
        return open_popup(kw_lines, "GraphQL Keyword")
      end
    end

    local gql = require("plugins.hurl.graphql")

    -- Check if schema is immediately available in cache or fetch it
    gql.get_schema(bufnr, function(schema, ep)
      local lines = M.resolve_graphql_hover(bufnr, schema, block_lines, cursor_row_in_block, col, symbol)
      if lines then
        open_popup(lines, "GraphQL Hover")
      else
        -- Fallback to Hurl doc or variable
        local hurl_doc = M.resolve_hurl_doc(symbol)
        if hurl_doc then
          open_popup(hurl_doc, "Hurl Reference")
        end
      end
    end)
    return
  end

  -- 3. Outside GraphQL block: Hurl native docs or variables
  local hurl_doc = M.resolve_hurl_doc(symbol)
  if hurl_doc then
    return open_popup(hurl_doc, "Hurl Reference")
  end

  -- Check if word corresponds to an environment variable or captured variable
  if symbol.kind == "word" then
    local env_mod = require("plugins.hurl.environment")
    local chain = env_mod.chain(bufnr)
    local found = false
    for _, file in ipairs(chain) do
      if vim.fn.filereadable(file) == 1 then
        for _, l in ipairs(vim.fn.readfile(file)) do
          local k = l:match("^%s*([%w_]+)%s*[:=]")
          if k == symbol.name then
            found = true
            break
          end
        end
      end
      if found then break end
    end

    if found then
      local lines = M.resolve_hurl_variable(bufnr, symbol.name)
      return open_popup(lines, "Hurl Variable")
    end
  end
end

return M
