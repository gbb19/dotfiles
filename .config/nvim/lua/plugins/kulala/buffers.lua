-- Buffer-local Kulala mappings for HTTP request documents.

local M = {}

local function call(method, needs_environment)
  return function()
    local bufnr = vim.api.nvim_get_current_buf()
    local invoke = function()
      require("kulala")[method]()
    end
    if needs_environment then
      require("plugins.kulala.environment").with_active(bufnr, invoke)
    else
      invoke()
    end
  end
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
  local url
  for _, value in pairs(env) do
    if type(value) == "string" and value:match("^https?://") then
      url = value
      break
    end
  end
  if type(url) ~= "string" or vim.trim(url) == "" then
    require("core.notify").notify("kulala_schema_failed", "Active environment has no URL/GRAPHQL_URL", {
      title = "Kulala GraphQL",
    })
    return
  end
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].kulala_synthetic = true
  vim.api.nvim_buf_set_name(scratch, vim.fs.joinpath(source_dir, (".kulala-schema-download-%d.http"):format(scratch)))
  local probe_lines = {
    "### __KulalaSchemaDownload",
    ("GRAPHQL %s HTTP/1.1"):format(url),
  }
  local variable_parser = require("kulala.parser.string_variables_parser")
  for name, value in pairs(shared_headers) do
    local resolved = variable_parser.parse(tostring(value), {}, env, true)
    probe_lines[#probe_lines + 1] = ("%s: %s"):format(name, resolved)
  end
  vim.list_extend(probe_lines, { "", "query __KulalaSchemaDownload {", "  __typename", "}" })
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, probe_lines)
  vim.bo[scratch].filetype = "http"

  local was_fixed = vim.wo[source_win].winfixbuf
  if was_fixed then vim.wo[source_win].winfixbuf = false end
  vim.api.nvim_win_set_buf(source_win, scratch)
  vim.api.nvim_win_set_cursor(source_win, { #probe_lines - 1, 2 })
  local ok, result, error = pcall(function()
    return require("kulala.cmd.kulala_core_bridge").graphql_introspect(scratch)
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
    require("core.notify").notify(
      "kulala_schema_downloaded",
      (result.fromCache and "Already cached: " or "Downloaded: ") .. tostring(result.host or "unknown host"),
      { title = "Kulala GraphQL" }
    )
  else
    require("core.notify").notify("kulala_schema_failed", tostring(error or (result and result.error) or "unknown error"), {
      title = "Kulala GraphQL",
    })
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
  local opts = { buffer = bufnr, silent = true }
  local function map(mode, lhs, method, desc, needs_environment)
    vim.keymap.set(mode, lhs, call(method, needs_environment), vim.tbl_extend("force", opts, {
      desc = "Kulala: " .. desc,
    }))
  end

  map({ "n", "v" }, "<leader>kr", "run", "Run Current Request", true)
  map({ "n", "v" }, "<leader>ka", "run_all", "Run All Requests", true)
  map("n", "<leader>kl", "replay", "Replay Last Request", true)
  map("n", "<leader>kf", "search", "Find Named Request")
  vim.keymap.set("n", "<leader>ke", function()
    require("plugins.kulala.environment").select(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Select Environment",
  }))
  vim.keymap.set("n", "<leader>k?", function()
    require("plugins.kulala.graphql").health(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: GraphQL Health",
  }))
  pcall(vim.keymap.del, "n", "<leader>kg", { buffer = bufnr })
  vim.keymap.set("n", "<leader>kg", function()
    local source_buf = vim.api.nvim_get_current_buf()
    require("plugins.kulala.environment").with_active(source_buf, function()
      download_graphql_schema(source_buf)
    end)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Download GraphQL Schema (Environment)",
  }))
  vim.keymap.set("n", "<leader>ks", function()
    local source_buf = vim.api.nvim_get_current_buf()
    require("plugins.kulala.environment").with_active(source_buf, function()
      require("plugins.kulala.schema").open()
    end)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Search GraphQL Schema",
  }))
  vim.keymap.set("n", "<leader>ki", function()
    local source_buf = vim.api.nvim_get_current_buf()
    require("plugins.kulala.environment").with_active(source_buf, function()
      require("plugins.kulala.inspect").toggle()
    end)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Inspect Resolved Request",
  }))
  vim.keymap.set("n", "<leader>ko", function()
    require("plugins.kulala.results").open_latest()
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Open Latest Result",
  }))
  vim.keymap.set("n", "<leader>kh", function()
    require("plugins.kulala.results").select_history()
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Result History",
  }))
  vim.keymap.set("n", "<leader>kx", function()
    require("plugins.kulala.examples").run_and_save(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Run and Save Example",
  }))
  vim.keymap.set("n", "<leader>kv", function()
    require("plugins.kulala.examples").browse(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: View Examples",
  }))
  map("n", "<leader>kc", "copy", "Copy Request as cURL", true)
  map("n", "<leader>kn", "jump_next", "Next Request")
  map("n", "<leader>kp", "jump_prev", "Previous Request")
end

function M.setup()
  vim.api.nvim_create_user_command("KulalaGraphQLHealth", function()
    require("plugins.kulala.graphql").health(vim.api.nvim_get_current_buf())
  end, { desc = "Check Kulala GraphQL completion health" })
  local group = vim.api.nvim_create_augroup("KulalaConfigBuffers", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "http", "rest" },
    callback = function(args)
      M.setup_buffer(args.buf)
    end,
  })

  if vim.bo.filetype == "http" or vim.bo.filetype == "rest" then
    M.setup_buffer(vim.api.nvim_get_current_buf())
  end
end

return M
