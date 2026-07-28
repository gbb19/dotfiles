-- Workspace-level trust boundary for project-controlled tooling.

local M = {
  root = nil,
  mode = "safe",
}

local state_version = 1
local once_env = "NVIM_WORKSPACE_TRUST_ONCE"
local safe_env = "NVIM_WORKSPACE_FORCE_SAFE"
local testing = false
local managed_directory_change = false

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function database_path()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "workspace-trust.json")
end

local function read_database(path)
  local file = io.open(path, "rb")
  if not file then return { version = state_version, workspaces = {} } end
  local contents = file:read("*a")
  file:close()

  local ok, decoded = pcall(vim.json.decode, contents)
  if not ok or type(decoded) ~= "table" or type(decoded.workspaces) ~= "table" then
    return { version = state_version, workspaces = {} }
  end
  return {
    version = state_version,
    workspaces = decoded.workspaces,
  }
end

local function write_database(path, database)
  local directory = vim.fs.dirname(path)
  if vim.fn.mkdir(directory, "p") == 0 and vim.fn.isdirectory(directory) ~= 1 then
    return false, "could not create the workspace trust directory"
  end

  local temporary = ("%s.tmp.%d"):format(path, vim.fn.getpid())
  local encoded = vim.json.encode({
    version = state_version,
    workspaces = database.workspaces,
  })
  local result = vim.fn.writefile({ encoded }, temporary, "b")
  if result ~= 0 then return false, "could not write the workspace trust database" end
  pcall(vim.uv.fs_chmod, temporary, 384) -- 0600

  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then
    pcall(vim.fn.delete, temporary)
    return false, tostring(rename_error or "could not replace the workspace trust database")
  end
  return true
end

local function notify(key, detail)
  require("core.notify").notify(key, detail, {
    title = "Workspace Security",
    timeout = 5000,
  })
end

---Resolve a workspace without invoking Git or another project executable.
---The nearest parent containing a .git file/directory is a distinct workspace,
---which naturally keeps linked worktrees separate from their primary checkout.
---@param start? string
---@return string
function M.resolve_root(start)
  local path = normalize(start or vim.fn.getcwd())
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type ~= "directory" then path = vim.fs.dirname(path) end
  local fallback = path

  while path and path ~= "" do
    if vim.uv.fs_stat(vim.fs.joinpath(path, ".git")) then return path end
    local parent = vim.fs.dirname(path)
    if parent == path then break end
    path = parent
  end
  return fallback
end

local function launch_root()
  local cwd = M.resolve_root(vim.fn.getcwd())
  if vim.uv.fs_stat(vim.fs.joinpath(cwd, ".git")) then return cwd end

  -- `nvim /some/project/file` should protect that project even when the
  -- launching shell stayed elsewhere. Prefer cwd whenever it is already a
  -- Git workspace so native :restart after a worktree jump cannot reuse an
  -- old file argument as the new trust identity.
  local argument = vim.fn.argv(0)
  if type(argument) == "string" and argument ~= "" and argument ~= "-" then
    local candidate = normalize(argument)
    if not vim.uv.fs_stat(candidate) then candidate = vim.fs.dirname(candidate) end
    return M.resolve_root(candidate)
  end
  return cwd
end

---Return whether a canonical workspace path is persistently trusted.
---@param root string
---@param path? string
---@return boolean
function M.is_persistently_trusted(root, path)
  root = normalize(root)
  return read_database(path or database_path()).workspaces[root] == true
end

---Persist or remove trust for one exact canonical workspace path.
---@param root string
---@param trusted boolean
---@param path? string
---@return boolean
---@return string|nil
function M.set_persistent_trust(root, trusted, path)
  root = normalize(root)
  path = path or database_path()
  local database = read_database(path)
  database.workspaces[root] = trusted and true or nil
  return write_database(path, database)
end

local function classify(root, opts)
  opts = opts or {}
  if testing then return "trusted", "test" end
  if vim.env[safe_env] == root then return "safe", "forced" end
  if vim.env[once_env] == root then return "trusted", "session" end
  if M.is_persistently_trusted(root, opts.database) then return "trusted", "persistent" end
  return "safe", "unknown"
end

---Initialize the security decision before any project-triggered tooling loads.
---@param opts? { root?: string, database?: string, test_trusted?: boolean }
---@return "trusted"|"safe"
function M.initialize(opts)
  opts = opts or {}
  -- Capture the test override before any trusted project configuration runs;
  -- later project code cannot mutate this internal decision through vim.g.
  testing = opts.test_trusted == true
  M.root = opts.root and M.resolve_root(opts.root) or launch_root()
  M.mode, M.reason = classify(M.root, opts)
  vim.g.workspace_safe_mode = M.mode == "safe"

  if M.mode == "safe" then
    -- These built-in project inputs are useful in trusted workspaces, but safe
    -- mode keeps the initial file read as small and inert as practical.
    vim.o.modeline = false
    vim.g.editorconfig = false
  end
  return M.mode
end

---@return boolean
function M.is_trusted()
  return M.mode == "trusted"
end

---@return boolean
function M.is_safe()
  return not M.is_trusted()
end

---Block a project-capable action while preserving navigation/editing.
---@param feature? string
---@return boolean
function M.require_trusted(feature)
  if M.is_trusted() then return true end
  notify("workspace_action_blocked", feature or "This action")
  return false
end

local function restart()
  local ok, err = pcall(vim.cmd, "restart")
  if not ok then
    notify("workspace_restart_failed", tostring(err))
    return false
  end
  return true
end

---Trust the current workspace for the lifetime of this Neovim process,
---including native :restart transitions.
---@return boolean
function M.trust_once()
  vim.env[safe_env] = nil
  vim.env[once_env] = M.root
  notify("workspace_trusted_once", vim.fn.fnamemodify(M.root, ":~"))
  return restart()
end

---Persist trust for the current canonical workspace and restart.
---@return boolean
function M.trust_always()
  local ok, err = M.set_persistent_trust(M.root, true)
  if not ok then
    notify("workspace_trust_failed", err)
    return false
  end
  vim.env[safe_env] = nil
  vim.env[once_env] = nil
  notify("workspace_trusted", vim.fn.fnamemodify(M.root, ":~"))
  return restart()
end

---Force safe mode for the current workspace without deleting persistent trust.
---@return boolean
function M.enter_safe_mode()
  vim.env[once_env] = nil
  vim.env[safe_env] = M.root
  return restart()
end

---Forget persistent trust, force safe mode, and restart.
---@return boolean
function M.forget()
  local ok, err = M.set_persistent_trust(M.root, false)
  if not ok then
    notify("workspace_trust_failed", err)
    return false
  end
  vim.env[once_env] = nil
  vim.env[safe_env] = M.root
  notify("workspace_forgotten", vim.fn.fnamemodify(M.root, ":~"))
  return restart()
end

local choices = {
  { label = "Open safely", action = function() end },
  { label = "Trust once & restart", action = M.trust_once },
  { label = "Always trust & restart", action = M.trust_always },
  { label = "Quit", action = function() vim.cmd("qa") end },
}

function M.prompt()
  if M.is_trusted() or #vim.api.nvim_list_uis() == 0 then return end
  local display = vim.fn.fnamemodify(M.root, ":~")
  vim.ui.select(choices, {
    prompt = "Unknown workspace · " .. display,
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice then choice.action() end
  end)
end

function M.status()
  if M.is_safe() then return "󰌾 SAFE" end
  return ""
end

---Change the global cwd for a caller that will immediately perform its own
---restart, avoiding a duplicate restart from the DirChanged boundary.
---@param path string
---@return boolean
---@return string|nil
function M.set_current_dir_for_restart(path)
  managed_directory_change = true
  local ok, err = pcall(vim.api.nvim_set_current_dir, path)
  managed_directory_change = false
  if not ok then return false, tostring(err) end
  return true, nil
end

function M.setup()
  vim.api.nvim_create_user_command("WorkspaceStatus", function()
    local status = M.is_trusted() and "trusted" or "safe"
    notify("workspace_status", ("%s · %s"):format(status, vim.fn.fnamemodify(M.root, ":~")))
  end, { desc = "Show workspace security status" })

  vim.api.nvim_create_user_command("WorkspaceTrustOnce", M.trust_once, {
    desc = "Trust this workspace for the current Neovim process and restart",
  })
  vim.api.nvim_create_user_command("WorkspaceTrust", M.trust_always, {
    desc = "Always trust this exact workspace path and restart",
  })
  vim.api.nvim_create_user_command("WorkspaceSafe", M.enter_safe_mode, {
    desc = "Restart this workspace in safe mode",
  })
  vim.api.nvim_create_user_command("WorkspaceForget", M.forget, {
    desc = "Forget workspace trust and restart in safe mode",
  })

  vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("WorkspaceSecurityPrompt", { clear = true }),
    callback = function() vim.schedule(M.prompt) end,
    once = true,
  })

  vim.api.nvim_create_autocmd("DirChanged", {
    group = vim.api.nvim_create_augroup("WorkspaceSecurityDirectory", { clear = true }),
    callback = function()
      if testing or managed_directory_change then
        return
      end
      local next_root = M.resolve_root(vim.fn.getcwd())
      if next_root == M.root then return end

      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].modified then
          pcall(vim.api.nvim_set_current_dir, M.root)
          notify("workspace_change_blocked", "save or discard modified buffers before changing workspace")
          return
        end
      end

      -- A restart is the security boundary: it tears down tooling belonging
      -- to the previous workspace before the new path is classified.
      vim.schedule(restart)
    end,
  })
end

return M
