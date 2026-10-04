-- lua/plugins/hurl/graphql/init.lua
-- GraphQL tooling entrypoint: endpoint detection, introspection download, and schema cache.

local M = {}

local schema_mod = require("plugins.hurl.graphql.schema")
local cached_schemas = {}

local INTROSPECTION_QUERY = [[query IntrospectionQuery {
  __schema {
    queryType { name }
    mutationType { name }
    types {
      kind
      name
      description
      fields(includeDeprecated: true) {
        name
        description
        args {
          name
          description
          defaultValue
          type {
            kind
            name
            ofType {
              kind
              name
              ofType {
                kind
                name
                ofType {
                  kind
                  name
                }
              }
            }
          }
        }
        type {
          kind
          name
          ofType {
            kind
            name
            ofType {
              kind
              name
              ofType {
                kind
                name
              }
            }
          }
        }
      }
      inputFields {
        name
        description
        type {
          kind
          name
          ofType {
            kind
            name
          }
        }
      }
      enumValues(includeDeprecated: true) {
        name
        description
      }
    }
  }
}]]

local function notify(key, detail, opts)
  require("core.notify").notify(key, detail, vim.tbl_extend("force", { title = "Hurl GraphQL" }, opts or {}))
end

---Sanitize endpoint URL to create a safe cache filename.
---@param endpoint string
---@return string
local function cache_path_for(endpoint)
  local safe = endpoint:gsub("https?://", ""):gsub("[^%w_.-]", "_")
  local cache_dir = vim.fs.joinpath(vim.fn.stdpath("cache"), "hurl", "graphql")
  vim.fn.mkdir(cache_dir, "p")
  return vim.fs.joinpath(cache_dir, safe .. ".json")
end

local function sanitize_url(raw)
  if not raw or type(raw) ~= "string" then return nil end
  local cleaned = raw:gsub("[\r\n]", ""):match("^%s*(.-)%s*$")
  if not cleaned or cleaned == "" then return nil end
  return cleaned
end

---Resolve an environment variable like {{graphql_api}} from active .env files.
---@param bufnr integer
---@param var_name string
---@return string|nil
local function resolve_env_variable(bufnr, var_name)
  local ok_env, env_mod = pcall(require, "plugins.hurl.environment")
  if not ok_env then return nil end
  local chain = env_mod.chain(bufnr)
  if #chain == 0 then
    local root = env_mod.project_root(bufnr)
    local env_map = env_mod.discover_envs(root, bufnr)
    chain = vim.tbl_values(env_map)
  end
  local pattern = "^%s*" .. vim.pesc(var_name) .. "%s*=%s*(.-)%s*$"
  local found = nil
  for _, file in ipairs(chain) do
    if vim.fn.filereadable(file) == 1 then
      for _, line in ipairs(vim.fn.readfile(file)) do
        local val = line:match(pattern)
        if val then
          val = val:gsub('^["\']', ''):gsub('["\']$', '')
          found = sanitize_url(val)
        end
      end
    end
  end
  return found
end

---Extract URL from an HTTP request line, resolving {{variables}} if needed.
---@param bufnr integer
---@param line string
---@return string|nil
local function extract_url_from_line(bufnr, line)
  if not line then return nil end
  line = line:gsub("[\r\n]", "")
  local raw = line:match("^%s*[A-Z]+%s+(%S+)")
  if not raw then return nil end

  raw = sanitize_url(raw)
  if not raw then return nil end

  if raw:match("^https?://") then
    return raw
  end

  local expanded = raw:gsub("{{([%w_]+)}}", function(var_name)
    local val = resolve_env_variable(bufnr, var_name)
    return val or ("{{" .. var_name .. "}}")
  end)

  expanded = sanitize_url(expanded)
  if expanded and expanded:match("^https?://") then
    return expanded
  end

  return nil
end

---Try to detect GraphQL endpoint from buffer content, environment, or buffer variables.
---@param bufnr? integer
---@return string|nil endpoint
function M.get_endpoint(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end

  -- 1. Explicit manual buffer override
  if vim.b[bufnr].hurl_graphql_manual_endpoint and vim.b[bufnr].hurl_graphql_manual_endpoint ~= "" then
    return vim.b[bufnr].hurl_graphql_manual_endpoint
  end

  local cursor_line = 1
  local ok_win, win = pcall(vim.api.nvim_get_current_win)
  if ok_win and vim.api.nvim_win_is_valid(win) then
    cursor_line = vim.api.nvim_win_get_cursor(win)[1]
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  -- 2. First look backwards from cursor to find the enclosing entry's request URL
  for idx = cursor_line, 1, -1 do
    local line = lines[idx]
    if line:match("^%s*[A-Z]+%s+https?://") or line:match("^%s*[A-Z]+%s+{{") then
      local url = extract_url_from_line(bufnr, line)
      if url then
        return url
      end
    end
  end

  -- 3. Search buffer outward from cursor for URL matching graphql
  local check_order = {}
  for offset = 1, math.max(cursor_line, #lines - cursor_line) do
    if cursor_line - offset >= 1 then check_order[#check_order + 1] = cursor_line - offset end
    if cursor_line + offset <= #lines then check_order[#check_order + 1] = cursor_line + offset end
  end

  for _, idx in ipairs(check_order) do
    local line = lines[idx]
    if line then
      local url = extract_url_from_line(bufnr, line)
      if url and (url:match("/graphql") or url:match("graphql") or line:match("graphql")) then
        return url
      end
    end
  end

  -- 4. Fallback: any HTTP request URL in buffer
  for _, line in ipairs(lines) do
    local url = extract_url_from_line(bufnr, line)
    if url then
      return url
    end
  end

  return nil
end

---Download GraphQL schema from endpoint asynchronously.
---@param endpoint string
---@param opts? { bufnr?: integer, force?: boolean }
---@param callback? fun(schema: table|nil, err: string|nil)
function M.download_schema(endpoint, opts, callback)
  opts = opts or {}
  callback = callback or function() end

  if not endpoint or endpoint == "" then
    callback(nil, "Endpoint URL is required")
    return
  end

  if not opts.force and cached_schemas[endpoint] then
    callback(cached_schemas[endpoint], nil)
    return
  end

  -- Check disk cache if not forcing
  local cache_file = cache_path_for(endpoint)
  if not opts.force and vim.fn.filereadable(cache_file) == 1 then
    local content = table.concat(vim.fn.readfile(cache_file), "\n")
    local parsed = schema_mod.parse(content)
    if parsed then
      cached_schemas[endpoint] = parsed
      callback(parsed, nil)
      return
    end
  end

  local body = vim.json.encode({ query = INTROSPECTION_QUERY })
  local cmd = {
    "curl",
    "-s",
    "-X", "POST",
    endpoint,
    "-H", "Content-Type: application/json",
    "-H", "User-Agent: Hurl/Nvim",
    "-d", body,
  }

  local progress_handle = nil
  local ok_fidget, fidget = pcall(require, "fidget.progress")
  if ok_fidget then
    progress_handle = fidget.handle.create({
      title = "GraphQL",
      message = "Downloading schema from " .. vim.fn.fnamemodify(endpoint, ":t"),
      lsp_client = { name = "graphql" },
    })
  end

  vim.system(cmd, { text = true }, function(obj)
    vim.schedule(function()
      if progress_handle then
        progress_handle:finish()
      end

      if obj.code ~= 0 or not obj.stdout or obj.stdout == "" then
        local err_msg = ("Failed to download schema (Exit code %d)"):format(obj.code)
        notify("hurl_graphql_error", err_msg, { level = vim.log.levels.ERROR })
        callback(nil, err_msg)
        return
      end

      local ok, data = pcall(vim.json.decode, obj.stdout)
      if not ok or not data or not data.data or not data.data.__schema then
        local err_msg = "Invalid GraphQL introspection response from " .. endpoint
        notify("hurl_graphql_error", err_msg, { level = vim.log.levels.ERROR })
        callback(nil, err_msg)
        return
      end

      -- Write to disk cache
      vim.fn.writefile(vim.split(obj.stdout, "\n", { plain = true }), cache_file)

      local parsed = schema_mod.parse(data)
      if parsed then
        cached_schemas[endpoint] = parsed
        local q_count = #parsed.queries
        local m_count = #parsed.mutations
        notify("hurl_graphql_success", ("Schema ready: %d queries, %d mutations"):format(q_count, m_count))
        callback(parsed, nil)
      else
        callback(nil, "Failed to parse schema types")
      end
    end)
  end)
end

---Get schema for the active buffer (cached or auto-downloaded).
---@param bufnr? integer
---@param callback fun(schema: table|nil, endpoint: string|nil)
function M.get_schema(bufnr, callback)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local endpoint = sanitize_url(M.get_endpoint(bufnr))

  if not endpoint then
    vim.ui.input({
      prompt = "GraphQL Endpoint URL: ",
      default = "https://rickandmortyapi.com/graphql",
    }, function(input)
      local clean_input = sanitize_url(input)
      if clean_input and clean_input ~= "" then
        vim.b[bufnr].hurl_graphql_endpoint = clean_input
        M.download_schema(clean_input, { bufnr = bufnr }, function(schema, err)
          callback(schema, clean_input)
        end)
      else
        callback(nil, nil)
      end
    end)
    return
  end

  if cached_schemas[endpoint] then
    callback(cached_schemas[endpoint], endpoint)
    return
  end

  M.download_schema(endpoint, { bufnr = bufnr }, function(schema, err)
    callback(schema, endpoint)
  end)
end

---Interactive command to manually download or refresh schema.
---@param bufnr? integer
---@param url? string
function M.interactive_download(bufnr, url)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ep = sanitize_url(url) or sanitize_url(M.get_endpoint(bufnr)) or "https://rickandmortyapi.com/graphql"
  local default_url = sanitize_url(ep) or "https://rickandmortyapi.com/graphql"

  vim.ui.input({
    prompt = "Download GraphQL Schema from: ",
    default = default_url,
  }, function(input)
    local clean_input = sanitize_url(input)
    if clean_input and clean_input ~= "" then
      vim.b[bufnr].hurl_graphql_endpoint = clean_input
      M.download_schema(clean_input, { bufnr = bufnr, force = true }, function(schema, err)
        if schema then
          -- Warm up schema cache
        end
      end)
    end
  end)
end

return M
