-- Database connection and environment profile management.

local M = {}

local shared = require("plugins.database.shared")
local jobs = require("plugins.database.jobs")

-- Track last failed notification timestamp per profile name to prevent notification spam on session restore
local _last_failed_notify = {}

-- A connection probe is cancellable at the process layer, but its callback may
-- already be queued in Neovim. Keep ownership in a monotonically increasing
-- generation so a late callback cannot mutate a newer profile.
local _connection_generations = {}
local interactive_scopes = { "query", "export", "explain" }

local function next_connection_generation(bufnr)
  local generation = (_connection_generations[bufnr] or 0) + 1
  _connection_generations[bufnr] = generation
  if vim.api.nvim_buf_is_valid(bufnr) then vim.b[bufnr].db_connection_generation = generation end
  return generation
end

local function invalidate_connection(bufnr)
  if type(bufnr) ~= "number" then return nil end
  local generation = next_connection_generation(bufnr)
  jobs.kill_for_buf(bufnr, "connection")
  require("plugins.database.metadata").invalidate(bufnr)
  return generation
end

--- Return false while an interactive database process is still alive or is
--- waiting for its process-exit callback after cancellation.  The job table
--- deliberately retains cancelled jobs until runner.lua observes exit, so a
--- profile switch cannot race a child that can still produce a callback.
local function can_change_connection(bufnr, should_notify)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then return false end
  if jobs.has_for_buf(bufnr, interactive_scopes) then
    if should_notify ~= false then require("core.notify").notify("db_connection_change_blocked") end
    return false
  end
  return true
end

local function current_connection_generation(bufnr) return _connection_generations[bufnr] or 0 end

local function connection_is_current(bufnr, generation)
  return vim.api.nvim_buf_is_valid(bufnr)
    and current_connection_generation(bufnr) == generation
    and vim.b[bufnr].db_connection_generation == generation
end

local function connection_url(bufnr)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local value = vim.b[bufnr].db
  if type(value) == "table" then value = value.url or value[1] end
  return type(value) == "string" and value ~= "" and value or nil
end

local function same_connection(left, right)
  if type(left) == "table" then left = left.url or left[1] end
  if type(right) == "table" then right = right.url or right[1] end
  return type(left) == "string" and left ~= "" and left == right
end

--- Capture the source identity for a delayed database execution.
---
--- Confirmation prompts are asynchronous.  Callers must capture this before
--- showing the prompt and validate it again immediately before spawning a
--- process, otherwise a buffer/profile switch can execute a stale URL.
function M.capture_execution(bufnr, db_url)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  if type(db_url) == "table" then db_url = db_url.url or db_url[1] end
  if type(db_url) ~= "string" or db_url == "" then return nil end
  return {
    bufnr = bufnr,
    db_url = db_url,
    generation = current_connection_generation(bufnr),
    profile = vim.b[bufnr].db_profile,
    service = vim.b[bufnr].db_service,
    db_file = vim.b[bufnr].db_file_path,
    active_at_capture = connection_url(bufnr),
  }
end

--- Return true only when a delayed execution still belongs to its source.
function M.execution_is_current(context)
  if type(context) ~= "table" or type(context.bufnr) ~= "number" then return false end
  local bufnr = context.bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) then return false end
  if current_connection_generation(bufnr) ~= context.generation then return false end
  if
    vim.b[bufnr].db_profile ~= context.profile
    or vim.b[bufnr].db_service ~= context.service
    or vim.b[bufnr].db_file_path ~= context.db_file
  then
    return false
  end

  local active = connection_url(bufnr)
  -- A caller may use the explicit db_url API before a connection is bound
  -- (for example a test or a manually configured scratch buffer).  Preserve
  -- that supported case, but reject every actual profile/URL transition.
  if active and not same_connection(active, context.db_url) then return false end
  if context.active_at_capture and not same_connection(active, context.active_at_capture) then return false end
  return true
end

local function find_db_file(bufnr)
  local workspace = require("core.workspace_security")
  if not workspace.is_buffer_allowed(bufnr) then return nil end
  local paths = require("core.workspace_path")
  local root = vim.b[bufnr].workspace_security_root or workspace.current_root()
  local filename = vim.api.nvim_buf_get_name(bufnr)
  local directory = filename == "" and vim.fn.getcwd() or vim.fs.dirname(paths.canonical(filename))
  directory = vim.uv.fs_realpath(directory)
  if not directory or workspace.workspace_for_path(directory, root) ~= root then return nil end

  -- vim.fs.find's upward stop excludes the parent itself and is never
  -- checked for the starting directory. Inspect the owning root exactly once.
  while directory do
    local candidate = paths.join(directory, ".db")
    local resolved = vim.uv.fs_realpath(candidate)
    if resolved then
      if vim.fn.filereadable(resolved) == 1 and workspace.workspace_for_path(resolved, root) == root then
        return resolved
      end
      return nil
    end
    if directory == root then break end
    local parent = paths.parent(directory)
    directory = parent and vim.uv.fs_realpath(parent)
  end
end

local function profile_file_is_secure(path, db_url)
  local has_inline_password = require("plugins.database.uri").has_inline_password(db_url)
  if not has_inline_password or not path or path == "" then return true end
  local stat = vim.uv.fs_stat(path)
  if not stat or not stat.mode then return false end
  return bit.band(stat.mode, 63) == 0 -- no group/world permission bits (0077)
end

M.profile_file_is_secure = profile_file_is_secure
M.connection_generation = current_connection_generation
M.invalidate_connection = invalidate_connection
M.connection_url = connection_url
M.can_change_connection = can_change_connection

--- Disconnect a buffer's connection after interactive work has fully exited.
--- A cancellation request alone is not sufficient; runner.lua removes the
--- tracked job from jobs.lua only from the vim.system exit callback.
function M.disconnect(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not can_change_connection(bufnr) then return false end
  return invalidate_connection(bufnr)
end

--- Bind the first profile from the nearest .db file to an SQL buffer.
--- @param bufnr? integer
function M.auto_bind(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local filepath = vim.api.nvim_buf_get_name(bufnr)
  if filepath == "" then return end

  local db_file = find_db_file(bufnr)
  if not db_file then return end

  local profiles, ordered_keys = M.parse_db_file(db_file)
  if #ordered_keys == 0 then return end

  local default_key = ordered_keys[1]
  local connection_url = profiles[default_key]
  if not connection_url or connection_url == "" then return end

  vim.b[bufnr].db_profile = default_key
  vim.b[bufnr].db_service = shared.get_service_name(connection_url, default_key)
  vim.b[bufnr].db_file_path = db_file
  vim.b[bufnr].db_connection_status = "connecting"
  pcall(function() require("lualine").refresh() end)

  M.test_connection_async(connection_url, bufnr, default_key, { is_auto = true })
end

--- Parse user connection profiles from a local .db file.
--- @param db_file_path string
--- @return table<string, string>  profiles map
--- @return string[]  ordered keys
function M.parse_db_file(db_file_path)
  local profiles = {}
  local ordered_keys = {}
  local f = io.open(db_file_path, "r")
  if not f then return profiles, ordered_keys end

  for line in f:lines() do
    line = vim.trim(line)
    if line ~= "" and not line:match("^#") and not line:match("^;") then
      -- Profile key must be a valid identifier (alphanumeric, underscore, hyphen)
      local key, val = line:match("^([%w_%-]+)%s*=%s*(.+)$")
      if key and val then
        profiles[key] = val
        table.insert(ordered_keys, key)
      else
        -- If it doesn't match the profile pattern, treat it as a raw connection string (only if no profiles loaded yet)
        if #ordered_keys == 0 then
          profiles["default"] = line
          table.insert(ordered_keys, "default")
        end
        break
      end
    end
  end
  f:close()
  return profiles, ordered_keys
end

--- Interactively switch the active database environment profile.
function M.switch_connection()
  local bufnr = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local source_identity = {
    generation = current_connection_generation(bufnr),
    profile = vim.b[bufnr].db_profile,
    db = connection_url(bufnr),
    db_file = vim.b[bufnr].db_file_path,
  }
  if not can_change_connection(bufnr) then return end
  local db_file_path = find_db_file(bufnr)
  if not db_file_path then
    require("core.notify").notify("db_no_configs")
    return
  end

  local profiles, ordered_keys = M.parse_db_file(db_file_path)

  if #ordered_keys == 0 then
    require("core.notify").notify("db_no_configs")
    return
  end

  vim.ui.select(ordered_keys, {
    prompt = "Select Database Environment:",
    format_item = function(key)
      local url = profiles[key]
      local db_name = shared.get_service_name(url, key)
      return string.format("%s (%s)", key, db_name)
    end,
  }, function(choice)
    if not choice then return end
    -- The picker callback may run long after the user changed buffers or
    -- another connection action invalidated this source. Recheck ownership
    -- at the mutation boundary, immediately before touching b: variables.
    if
      not vim.api.nvim_buf_is_valid(bufnr)
      or vim.api.nvim_get_current_buf() ~= bufnr
      or not vim.api.nvim_win_is_valid(source_win)
      or vim.api.nvim_win_get_buf(source_win) ~= bufnr
      or current_connection_generation(bufnr) ~= source_identity.generation
      or vim.b[bufnr].db_profile ~= source_identity.profile
      or vim.b[bufnr].db_file_path ~= source_identity.db_file
      or connection_url(bufnr) ~= source_identity.db
      or find_db_file(bufnr) ~= db_file_path
    then
      require("core.notify").notify("db_connection_switch_stale")
      return
    end
    if not can_change_connection(bufnr) then return end
    local db_url = profiles[choice]
    if type(db_url) ~= "string" or db_url == "" then return end

    -- Bind display profile and path immediately
    vim.b[bufnr].db_profile = choice
    vim.b[bufnr].db_file_path = db_file_path
    -- Extract and bind db_service immediately
    local db_service = shared.get_service_name(db_url, choice)
    vim.b[bufnr].db_service = db_service

    -- Invalidate the old callback before clearing the connection so no query
    -- or delayed probe can repopulate it after this switch.
    invalidate_connection(bufnr)

    -- Clear buffer-local connection immediately so no query can slip through
    -- using the old connection while the new test is still in flight.
    vim.b[bufnr].db = nil
    vim.w.db = nil
    vim.t.db = nil

    -- Set status to connecting and reload statusline
    vim.b[bufnr].db_connection_status = "connecting"
    pcall(function() require("lualine").refresh() end)

    -- Trigger autocmd to notify database and completion systems
    vim.api.nvim_exec_autocmds("User", { pattern = "DBConnectionChanged" })

    -- Clear autocomplete column and table caches for the new connection schema
    pcall(function()
      require("plugins.database.columns").clear_cache()
      require("plugins.database.tables").clear_cache()
    end)

    -- Reset throttle for this connection profile on explicit user action
    local notify_key = db_service .. ":" .. choice
    _last_failed_notify[notify_key] = nil

    -- Run test connection asynchronously
    M.test_connection_async(db_url, bufnr, choice, { is_auto = false })
  end)
end

--- Asynchronously test database connection.
--- If it succeeds, sets b:db and omnifunc to enable autocomplete.
--- If it fails, clears b:db and omnifunc to prevent autocomplete errors.
--- @param db_url string
--- @param bufnr integer
--- @param profile_name string
--- @param opts? { is_auto?: boolean }
function M.test_connection_async(db_url, bufnr, profile_name, opts)
  opts = opts or {}
  local is_auto = opts.is_auto or false
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then return end
  local generation = next_connection_generation(bufnr)
  local adapter = shared.get_adapter(db_url)

  if not adapter then
    vim.b[bufnr].db_connection_status = "failed"
    pcall(function() require("lualine").refresh() end)
    return
  end
  local db_file_path = vim.b[bufnr].db_file_path
  if not profile_file_is_secure(db_file_path, db_url) then
    vim.b[bufnr].db_connection_status = "failed"
    vim.b[bufnr].db = nil
    require("core.notify").notify("db_profile_permissions", vim.fn.fnamemodify(db_file_path, ":~"))
    pcall(function() require("lualine").refresh() end)
    return
  end

  -- Kill any existing connection test for this buffer before starting a new one
  jobs.kill_for_buf(bufnr, "connection")

  local format = adapter == "mysql" and "machine" or "table"
  local spec, build_error = shared.build_process(db_url, {
    format = format,
    connect_timeout = 3,
  })
  if not spec then
    vim.b[bufnr].db_connection_status = "failed"
    pcall(function() require("lualine").refresh() end)
    require("core.notify").notify("db_connection_failed", build_error)
    return
  end

  require("plugins.database.runner").run(spec, {
    bufnr = bufnr,
    scope = "connection",
    stdin = "SELECT 1;",
    max_output_bytes = 1024 * 1024,
    timeout_ms = 5000,
  }, function(result)
    if not connection_is_current(bufnr, generation) then return end
    result = result or {}

    -- A killed probe is neutral. Do not turn an explicit switch or a manual
    -- cancellation into a visible failure.
    if result.cancelled then return end

    if result.code == 0 and not result.output_limit and not result.timed_out then
      vim.b[bufnr].db_connection_status = "connected"
      vim.b[bufnr].db = db_url
      vim.bo[bufnr].omnifunc = ""

      require("plugins.database.metadata").prefetch(db_url, bufnr)

      -- Dynamically launch postgres_lsp for this postgres buffer
      if adapter == "postgres" then
        pcall(function()
          local db_file = vim.b[bufnr].db_file_path or vim.fn.getcwd()
          local blink_ok, blink = pcall(require, "blink.cmp")
          local capabilities = blink_ok and blink.get_lsp_capabilities() or vim.lsp.protocol.make_client_capabilities()
          vim.lsp.start({
            name = "postgres_lsp",
            cmd = { "postgres-language-server", "lsp-proxy" },
            root_dir = vim.fs.dirname(db_file),
            capabilities = capabilities,
          }, { bufnr = bufnr })
        end)
      end

      -- b:db and omnifunc are now set — completion will fetch on first trigger.
    else
      vim.b[bufnr].db_connection_status = "failed"
      vim.b[bufnr].db = nil
      vim.bo[bufnr].omnifunc = ""

      -- Derive service name universally
      local service_name = shared.get_service_name(db_url, profile_name)
      local notify_key = service_name .. ":" .. tostring(profile_name or "default")

      local now = os.time()
      local last_time = _last_failed_notify[notify_key] or 0

      local should_notify = false
      if not is_auto then
        should_notify = true
      elseif now - last_time > 15 then
        should_notify = true
      end

      if should_notify then
        _last_failed_notify[notify_key] = now
        local err = require("plugins.database.uri").redact(vim.trim(result.stderr or ""), db_url)
        if result.timed_out then err = "Connection test timed out after 5 seconds" end
        require("core.notify").notify("db_connection_failed", err, {
          title = string.format("[%s] Connection failed", service_name),
          timeout = 8000,
        })
      end
    end

    -- Refresh statusline to show updated connection status
    pcall(function() require("lualine").refresh() end)
  end)
end

vim.api.nvim_create_autocmd("BufDelete", {
  group = vim.api.nvim_create_augroup("DatabaseConnectionGenerations", { clear = true }),
  callback = function(args)
    -- Keep the generation invalidated even after the buffer id is no longer
    -- valid; a queued callback still carries the old numeric id.
    _connection_generations[args.buf] = (_connection_generations[args.buf] or 0) + 1
  end,
})

return M
