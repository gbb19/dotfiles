-- Buffer-local Kulala mappings for HTTP request documents.

local M = {}

local function call(method, needs_environment)
  return function()
    local bufnr = vim.api.nvim_get_current_buf()
    local invoke = function() require("kulala")[method]() end
    if needs_environment then
      require("plugins.kulala.environment").with_active(bufnr, invoke)
    else
      invoke()
    end
  end
end

local function get_best_url(env, buf_lines)
  if type(env) ~= "table" then env = {} end
  local priority_keys = { "GRAPHQL_URL", "graphql_url", "URL", "url", "HTTP_URL", "http_url", "ENDPOINT", "endpoint" }
  for _, key in ipairs(priority_keys) do
    local val = env[key]
    if type(val) == "string" and val:match("^https?://") then return val end
  end

  for _, val in pairs(env) do
    if type(val) == "string" and val:match("^https?://") then return val end
  end

  if type(buf_lines) == "table" then
    local variable_parser = require("kulala.parser.string_variables_parser")
    for _, line in ipairs(buf_lines) do
      local var_key = line:match("GRAPHQL%s+{{([^}]+)}}") or line:match("POST%s+{{([^}]+)}}")
      if var_key and type(env[var_key]) == "string" then
        local resolved = variable_parser.parse(tostring(env[var_key]), {}, env, true)
        if resolved:match("^https?://") then return resolved end
      end
      local direct_url = line:match("^%s*GRAPHQL%s+(https?://%S+)") or line:match("^%s*POST%s+(https?://%S+)")
      if direct_url then
        local resolved = variable_parser.parse(direct_url, {}, env, true)
        if resolved:match("^https?://") then return resolved end
      end
    end
  end

  local sys_url = vim.fn.getenv("URL") or vim.fn.getenv("GRAPHQL_URL")
  if type(sys_url) == "string" and sys_url:match("^https?://") then return sys_url end

  return nil
end

local function download_graphql_schema(bufnr)
  local source_win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(source_win)
  local source_path = vim.api.nvim_buf_get_name(bufnr)
  local source_dir = source_path ~= "" and vim.fs.dirname(source_path) or vim.fn.getcwd()
  local env = require("kulala.parser.env").get_env()
  local shared_headers = {}
  local env_files = vim.fs.find({ "http-client.env.json", "http-client.private.env.json" }, {
    path = source_dir,
    upward = true,
    type = "file",
  })
  for _, env_file in ipairs(env_files) do
    local decoded = vim.json.decode(table.concat(vim.fn.readfile(env_file), "\n"))
    local shared = decoded and decoded["$kulalaShared"]
    local headers = shared and shared["$kulalaDefaultHeaders"]
    if type(headers) == "table" then shared_headers = vim.tbl_deep_extend("force", shared_headers, headers) end
  end

  local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local schema_mod = require("plugins.kulala.schema")
  local prefix = schema_mod.request_prefix(buf_lines, cursor[1])

  local probe_lines = {}
  if prefix then
    probe_lines = vim.deepcopy(prefix)
    if probe_lines[1] and probe_lines[1]:match("^%s*###") then probe_lines[1] = "### __KulalaSchemaDownload" end
  else
    local url = get_best_url(env, buf_lines)
    if type(url) ~= "string" or vim.trim(url) == "" then
      require("core.notify").notify("kulala_schema_failed", "Active environment has no URL/GRAPHQL_URL", {
        title = "Kulala GraphQL",
      })
      return
    end
    probe_lines = {
      "### __KulalaSchemaDownload",
      ("GRAPHQL %s HTTP/1.1"):format(url),
    }
  end

  local seen_headers = {}
  for _, line in ipairs(probe_lines) do
    local h_name = line:match("^([%w%-]+):")
    if h_name then seen_headers[h_name:lower()] = true end
  end

  local variable_parser = require("kulala.parser.string_variables_parser")
  for name, value in pairs(shared_headers) do
    if not seen_headers[name:lower()] then
      seen_headers[name:lower()] = true
      local resolved = variable_parser.parse(tostring(value), {}, env, true)
      probe_lines[#probe_lines + 1] = ("%s: %s"):format(name, resolved)
    end
  end

  local env_headers = type(env) == "table" and env["$kulalaDefaultHeaders"]
  if type(env_headers) == "table" then
    for name, value in pairs(env_headers) do
      if not seen_headers[name:lower()] then
        seen_headers[name:lower()] = true
        local resolved = variable_parser.parse(tostring(value), {}, env, true)
        probe_lines[#probe_lines + 1] = ("%s: %s"):format(name, resolved)
      end
    end
  end

  vim.list_extend(probe_lines, { "", "query __KulalaSchemaDownload {", "  __typename", "}" })

  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].kulala_synthetic = true
  vim.api.nvim_buf_set_name(scratch, vim.fs.joinpath(source_dir, (".kulala-schema-download-%d.http"):format(scratch)))
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, probe_lines)
  vim.bo[scratch].filetype = "http"

  local was_fixed = vim.wo[source_win].winfixbuf
  if was_fixed then vim.wo[source_win].winfixbuf = false end
  vim.api.nvim_win_set_buf(source_win, scratch)
  vim.api.nvim_win_set_cursor(source_win, { #probe_lines - 1, 2 })
  local ok, result, error = pcall(function()
    local bridge = require("kulala.cmd.kulala_core_bridge")
    if type(bridge.clear_graphql_schema) == "function" then pcall(bridge.clear_graphql_schema) end
    return bridge.graphql_introspect(scratch)
  end)
  if vim.api.nvim_win_is_valid(source_win) then
    vim.wo[source_win].winfixbuf = false
    vim.api.nvim_win_set_buf(source_win, bufnr)
    vim.api.nvim_win_set_cursor(source_win, cursor)
    vim.wo[source_win].winfixbuf = was_fixed
  end
  if vim.api.nvim_buf_is_valid(scratch) then vim.api.nvim_buf_delete(scratch, { force = true }) end
  if not ok then
    require("core.notify").notify("kulala_schema_failed", tostring(error), { title = "Kulala GraphQL" })
  elseif result and result.ok == true then
    -- Keep the last valid endpoint cache available while introspection runs;
    -- invalidate it only after Kulala confirms the database update.  Emit a
    -- User event so completion/hover integrations can observe the update
    -- without polling or flushing unrelated endpoint caches.
    local gql_mod = package.loaded["plugins.kulala.graphql"]
    local updated_host = result.host
    if (not updated_host or updated_host == "") and gql_mod and type(gql_mod.resolve_endpoint) == "function" then
      local endpoint_ok, endpoint = pcall(gql_mod.resolve_endpoint, bufnr)
      if endpoint_ok then updated_host = endpoint end
    end
    local event_ok = pcall(vim.api.nvim_exec_autocmds, "User", {
      pattern = "KulalaGraphQLSchemaUpdated",
      modeline = false,
      data = { host = updated_host },
    })
    if not event_ok and gql_mod and type(gql_mod.invalidate_endpoint) == "function" then
      -- The event is the primary integration boundary.  Keep a direct
      -- fallback only for an API/dispatch failure so a loaded cache cannot
      -- stay stale when User autocmd dispatch is unavailable.
      pcall(gql_mod.invalidate_endpoint, updated_host)
    end
    require("core.notify").notify(
      "kulala_schema_downloaded",
      (result.fromCache and "Already cached: " or "Downloaded: ") .. tostring(updated_host or "unknown host"),
      { title = "Kulala GraphQL" }
    )
  else
    require("core.notify").notify(
      "kulala_schema_failed",
      tostring(error or (result and result.error) or "unknown error"),
      {
        title = "Kulala GraphQL",
      }
    )
  end
end

---@param bufnr integer
function M.setup_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  if vim.b[bufnr].kulala_synthetic or vim.api.nvim_buf_get_name(bufnr):match("^kulala://") then return end

  vim.b[bufnr].kulala_configured = true
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.treesitter.start, bufnr) end
  end)
  local opts = { buf = bufnr, silent = true }
  local function map(mode, lhs, method, desc, needs_environment)
    vim.keymap.set(
      mode,
      lhs,
      call(method, needs_environment),
      vim.tbl_extend("force", opts, {
        desc = "Kulala: " .. desc,
      })
    )
  end

  local function show_completion()
    if not vim.api.nvim_buf_is_valid(bufnr) then return end
    local has_client = vim.iter(vim.lsp.get_clients({ bufnr = bufnr })):any(
      function(client)
        return client.name == "kulala-core-lsp" and client:supports_method("textDocument/completion", bufnr)
      end
    )
    if not has_client then
      require("core.notify").notify("kulala_completion_lsp_missing")
      return
    end

    local graphql = require("plugins.kulala.graphql")
    local providers = graphql.is_context(bufnr) and { "kulala_graphql" } or { "lsp" }
    local ok, blink = pcall(require, "blink.cmp")
    if not ok then
      require("core.notify").notify("config_completion_failed", tostring(blink), { title = "Kulala" })
      return
    end
    blink.show({ providers = providers })
  end

  -- Some terminals encode Ctrl-Space as Ctrl-@, <C-Space>, or <C-space>.
  -- Define all spellings buffer-locally so manual HTTP completion never depends
  -- on the global preset or terminal normalization.
  vim.keymap.set(
    "i",
    "<C-Space>",
    show_completion,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Show Completion",
    })
  )
  vim.keymap.set(
    "i",
    "<C-space>",
    show_completion,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Show Completion",
    })
  )
  vim.keymap.set(
    "i",
    "<C-@>",
    show_completion,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Show Completion",
    })
  )

  map({ "n", "v" }, "<leader>kr", "run", "Run Current Request", true)
  map({ "n", "v" }, "<leader>ka", "run_all", "Run All Requests", true)
  map("n", "<leader>kl", "replay", "Replay Last Request", true)
  map("n", "<leader>kf", "search", "Find Named Request")
  vim.keymap.set(
    "n",
    "<leader>kC",
    function()
      local upstream = require("plugins.kulala.upstream")
      local _, error = upstream.interrupt_requests()
      if error then
        require("core.notify").notify("kulala_request_cancel_failed", error, { title = "Kulala" })
        return
      end

      -- Kulala's killed subprocess does not emit after_request, so finish the
      -- matching Fidget handle ourselves.  The bridge may still invoke its
      -- completion callback with an empty stdout; mark that result as a user
      -- cancellation so it does not become an error notification.
      local cancelled = require("plugins.kulala.progress").cancel_latest()
      local token = cancelled and upstream.note_cancelled_request() or nil
      -- Close the upstream response split immediately.  If kulala-core emits a
      -- late cancellation response, the after_request handler closes it again.
      upstream.close_response_ui()
      if token then
        for _, delay in ipairs({ 100, 500, 1500 }) do
          vim.defer_fn(function()
            if upstream.cancellation_active(token) then upstream.close_response_ui() end
          end, delay)
        end
      end
    end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Cancel Request",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>ke",
    function() require("plugins.kulala.environment").select(bufnr) end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Select Environment",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>k?",
    function() require("plugins.kulala.graphql").health(bufnr) end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: GraphQL Health",
    })
  )
  pcall(vim.keymap.del, "n", "<leader>kg", { buf = bufnr })
  vim.keymap.set(
    "n",
    "<leader>kg",
    function()
      local source_buf = vim.api.nvim_get_current_buf()
      require("plugins.kulala.environment").with_active(source_buf, function() download_graphql_schema(source_buf) end)
    end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Download GraphQL Schema (Environment)",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>ks",
    function()
      local source_buf = vim.api.nvim_get_current_buf()
      require("plugins.kulala.environment").with_active(
        source_buf,
        function() require("plugins.kulala.schema").open() end
      )
    end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Search GraphQL Schema",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>ki",
    function()
      local source_buf = vim.api.nvim_get_current_buf()
      require("plugins.kulala.environment").with_active(
        source_buf,
        function() require("plugins.kulala.inspect").toggle() end
      )
    end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Inspect Resolved Request",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>ko",
    function() require("plugins.kulala.results").open_latest() end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Open Latest Result",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>kh",
    function() require("plugins.kulala.results").select_history() end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Result History",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>kx",
    function() require("plugins.kulala.results").clear_buffer_results(bufnr) end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Clear Buffer Results",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>kd",
    function() require("plugins.kulala.examples").run_and_save(bufnr) end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: Run and Save Example",
    })
  )
  vim.keymap.set(
    "n",
    "<leader>kv",
    function() require("plugins.kulala.examples").browse(bufnr) end,
    vim.tbl_extend("force", opts, {
      desc = "Kulala: View Examples",
    })
  )
  map("n", "<leader>kc", "copy", "Copy Request as cURL", true)
  map("n", "<leader>kn", "jump_next", "Next Request")
  map("n", "<leader>kp", "jump_prev", "Previous Request")
end

function M.setup()
  vim.api.nvim_create_user_command(
    "KulalaGraphQLHealth",
    function() require("plugins.kulala.graphql").health(vim.api.nvim_get_current_buf()) end,
    { desc = "Check Kulala GraphQL completion health" }
  )
  local group = vim.api.nvim_create_augroup("KulalaConfigBuffers", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "http", "rest" },
    callback = function(args) M.setup_buffer(args.buf) end,
  })

  if vim.bo.filetype == "http" or vim.bo.filetype == "rest" then M.setup_buffer(vim.api.nvim_get_current_buf()) end
end

return M
