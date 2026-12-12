-- Workspace-level trust boundary for project-controlled tooling.

local M = {
  root = nil,
  mode = "safe",
}

local state_version = 1
local safe_env = "NVIM_WORKSPACE_FORCE_SAFE"
local restart_cwd_env = "NVIM_WORKSPACE_RESTART_CWD"
local testing = false
local managed_directory_change = false
local pending_launch_path = nil
local pending_launch_cwd = nil
local session_trust = require("core.workspace_security.session")
local restart
local trusted_roots = {}

local paths = require("core.workspace_path")
local normalize = paths.canonical

local function database_path() return paths.join(vim.fn.stdpath("state"), "workspace-trust.json") end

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

  local temporary = ("%s.tmp.%d.%d"):format(path, vim.fn.getpid(), vim.uv.hrtime())
  local encoded = vim.json.encode({
    version = state_version,
    workspaces = database.workspaces,
  })
  local wrote, result = pcall(vim.fn.writefile, { encoded }, temporary, "b")
  if not wrote or result ~= 0 then
    pcall(vim.fn.delete, temporary)
    return false, "could not write the workspace trust database"
  end
  pcall(vim.uv.fs_chmod, temporary, 384) -- 0600

  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then
    pcall(vim.fn.delete, temporary)
    return false, tostring(rename_error or "could not replace the workspace trust database")
  end
  return true
end

local function acquire_database_lock(path)
  local directory = vim.fs.dirname(path)
  if vim.fn.mkdir(directory, "p") == 0 and vim.fn.isdirectory(directory) ~= 1 then
    return nil, "could not create the workspace trust directory"
  end

  local lock = path .. ".lock"
  local deadline = vim.uv.hrtime() + 1500 * 1000000
  repeat
    if vim.uv.fs_mkdir(lock, 448) then return lock, nil end -- 0700

    local stat = vim.uv.fs_stat(lock)
    local modified = stat and stat.mtime and stat.mtime.sec
    if modified and os.time() - modified > 30 then pcall(vim.uv.fs_rmdir, lock) end
    if vim.uv.hrtime() >= deadline then break end
    vim.wait(20)
  until false
  return nil, "workspace trust database is busy; try again"
end

local function with_database_lock(path, callback)
  local lock, lock_error = acquire_database_lock(path)
  if not lock then return false, lock_error end

  local ok, result, detail = xpcall(callback, debug.traceback)
  pcall(vim.uv.fs_rmdir, lock)
  if not ok then return false, result end
  return result, detail
end

local function notify(key, detail)
  require("core.notify").notify(key, detail, {
    title = "Workspace Security",
    timeout = 5000,
  })
end

---Return whether a path is a plausible Git metadata marker without invoking
---Git. An empty `.git` directory can be left behind by an editor/sandbox
---mount and must not split an otherwise continuous parent repository.
---@param path string
---@return boolean
local function is_git_marker(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return false end
  if stat.type ~= "directory" then return true end

  local scanner = vim.uv.fs_scandir(path)
  -- Keep an unreadable marker conservative; only a directory confirmed to be
  -- empty is safe to ignore.
  if not scanner then return true end
  return vim.uv.fs_scandir_next(scanner) ~= nil
end

---Resolve a workspace without invoking Git or another project executable.
---The nearest parent containing a .git file/non-empty directory is a distinct
---workspace, which naturally keeps linked worktrees separate from their
---primary checkout.
---@param start? string
---@return string
function M.resolve_root(start)
  local path = normalize(start or vim.fn.getcwd())
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type ~= "directory" then path = normalize(vim.fs.dirname(path)) end
  local fallback = path

  while path and path ~= "" do
    -- dirname uses forward slashes on Windows. Return the same native
    -- realpath used by workspace tabs, trust records and restart grants.
    if is_git_marker(paths.join(path, ".git")) then return normalize(path) end
    path = paths.parent(path)
  end
  return fallback
end

local function launch_root(prefer_cwd)
  local cwd = M.resolve_root(vim.fn.getcwd())
  if prefer_cwd then return cwd end

  -- `nvim /some/project/file` should protect that project even when the
  -- launching shell stayed inside another Git workspace. Config-managed
  -- restarts explicitly prefer their new cwd so an old argv cannot reclaim
  -- the previous workspace identity.
  local argument = vim.fn.argv(0)
  if type(argument) == "string" and argument ~= "" and argument ~= "-" then
    local argument_path = normalize(argument)
    -- Git launches its editor with this external control file as argv, but it
    -- belongs to the linked worktree in cwd rather than a standalone workspace.
    if M.is_git_editor_artifact(argument_path, cwd) then return cwd end
    local candidate = argument_path
    if not vim.uv.fs_stat(candidate) then candidate = vim.fs.dirname(candidate) end
    local root = M.resolve_root(candidate)
    if root ~= cwd then
      pending_launch_path = argument_path
      pending_launch_cwd = root
    end
    return root
  end
  return cwd
end

local function is_within(path, root)
  local relative = vim.fs.relpath(root, path)
  return relative ~= nil and relative ~= ".." and not relative:match("^%.%.[/\\]")
end

local function is_internal_runtime_path(path)
  -- Neovim owns this private, process-scoped directory. Plugins use it for
  -- generated previews and result buffers that do not represent a workspace.
  -- `normalize()` resolves existing symlinks so a link escaping the runtime
  -- directory does not inherit this exception.
  -- `tempname()` may point at a not-yet-created file through macOS's `/var`
  -- symlink, so resolve both lexical paths before applying the boundary.
  local resolved = vim.fn.resolve(path)
  local process_temp = vim.fn.resolve(vim.fs.dirname(vim.fn.tempname()))
  return is_within(resolved, vim.fn.resolve(vim.fn.stdpath("run")))
    or is_within(resolved, process_temp)
end

local function normalize_metadata_path(value, relative_to)
  if type(value) ~= "string" or value == "" then return nil end
  local absolute = value:sub(1, 1) == "/" or value:match("^%a:[/\\]") ~= nil or value:sub(1, 2) == "\\\\"
  if not absolute then value = paths.join(relative_to, value) end
  return normalize(value)
end

local function read_metadata_path(path, relative_to)
  local file = io.open(path, "rb")
  if not file then return nil end
  local value = file:read("*l")
  file:close()
  return normalize_metadata_path(value and value:gsub("\r$", ""), relative_to)
end

local function normalize_file_path(path)
  local normalized = normalize(path)
  if vim.uv.fs_stat(normalized) then return normalized end
  return paths.join(normalize(vim.fs.dirname(normalized)), vim.fs.basename(normalized))
end

---Return whether a path is Git's commit-message file for the exact linked
---worktree root. Both sides of the standard worktree metadata link must agree;
---a project cannot gain this exception by pointing its `.git` file elsewhere.
---@param path string
---@param root? string
---@return boolean
function M.is_git_editor_artifact(path, root)
  root = normalize(root or M.root or M.current_root() or vim.fn.getcwd())
  local dotgit = paths.join(root, ".git")
  local dotgit_stat = vim.uv.fs_stat(dotgit)
  if not dotgit_stat or dotgit_stat.type ~= "file" then return false end

  local file = io.open(dotgit, "rb")
  if not file then return false end
  local line = file:read("*l")
  file:close()
  local pointer = line and line:match("^gitdir:%s*(.-)%s*$")
  local gitdir = normalize_metadata_path(pointer, root)
  if not gitdir then return false end
  local gitdir_stat = vim.uv.fs_stat(gitdir)
  if not gitdir_stat or gitdir_stat.type ~= "directory" then return false end

  local worktrees_dir = vim.fs.dirname(gitdir)
  local common_dir = vim.fs.dirname(worktrees_dir)
  if vim.fs.basename(worktrees_dir) ~= "worktrees" or vim.fs.basename(common_dir) ~= ".git" then return false end
  local common_stat = vim.uv.fs_stat(common_dir)
  if not common_stat or common_stat.type ~= "directory" then return false end

  local back_pointer = read_metadata_path(paths.join(gitdir, "gitdir"), gitdir)
  if back_pointer ~= normalize(dotgit) then return false end
  return normalize_file_path(path) == normalize_file_path(paths.join(gitdir, "COMMIT_EDITMSG"))
end

---Resolve the workspace identity for a file while keeping ordinary nested
---directories inside a non-Git workspace. A nested Git checkout remains a
---separate boundary.
---@param path string
---@param current_root? string
---@return string
function M.workspace_for_path(path, current_root)
  path = normalize(path)
  local stat = vim.uv.fs_stat(path)
  local directory = stat and stat.type == "directory" and path or vim.fs.dirname(path)
  local root = M.resolve_root(directory)
  current_root = normalize(current_root or M.current_root() or M.root or vim.fn.getcwd())

  if not is_git_marker(paths.join(root, ".git")) and is_within(root, current_root) then return current_root end
  return root
end

local function has_modified_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].modified then return true end
  end
  return false
end

local function save_workspace_session()
  if not M.is_trusted() then return true, nil end
  return require("core.workspace_session").save({ quiet = true })
end

local function quarantine_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  vim.b[bufnr].workspace_security_quarantined = true
  vim.bo[bufnr].buflisted = false
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].modeline = false
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].undofile = false
end

local function protect_git_editor_artifact(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  vim.b[bufnr].workspace_security_git_editor_artifact = true
  vim.b[bufnr].editorconfig = false
  vim.b[bufnr].disable_autoformat = true
  vim.bo[bufnr].modeline = false
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].undofile = false
end

local function fallback_buffer(target, preferred)
  if
    preferred >= 0
    and preferred ~= target
    and vim.api.nvim_buf_is_valid(preferred)
    and vim.api.nvim_buf_is_loaded(preferred)
    and vim.b[preferred].workspace_security_quarantined ~= true
  then
    return preferred
  end

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if
      bufnr ~= target
      and vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_buf_is_loaded(bufnr)
      and vim.bo[bufnr].buflisted
      and vim.b[bufnr].workspace_security_quarantined ~= true
    then
      return bufnr
    end
  end
  return vim.api.nvim_create_buf(true, false)
end

local function redirect_buffer(target, source, path, root, repeated_launch)
  vim.schedule(function()
    local replacement = fallback_buffer(target, source)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == target then
        if vim.wo[win].winfixbuf then vim.wo[win].winfixbuf = false end
        pcall(vim.api.nvim_win_set_buf, win, replacement)
      end
    end
    if vim.api.nvim_buf_is_valid(target) then pcall(vim.api.nvim_buf_delete, target, { force = true }) end

    if repeated_launch then
      notify("workspace_nested_nvim_failed", "Workspace mismatch while opening " .. path)
      return
    end

    local ok, terminal = pcall(require, "plugins.snacks.terminal")
    if not ok then
      notify("workspace_nested_nvim_failed", tostring(terminal))
      return
    end
    local opened, terminal_error = pcall(terminal.open_nvim, path, root)
    if not opened then notify("workspace_nested_nvim_failed", tostring(terminal_error)) end
  end)
end

local function enter_global_quarantine()
  M.mode = "safe"
  M.reason = "transition"
  vim.g.workspace_safe_mode = true
  vim.o.modeline = false
  vim.g.editorconfig = false

  for _, client in ipairs(vim.lsp.get_clients()) do
    pcall(client.stop, client, true)
  end
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    pcall(vim.treesitter.stop, bufnr)
  end

  if package.loaded["gitsigns"] then
    pcall(function() require("gitsigns").detach_all() end)
    pcall(vim.api.nvim_del_augroup_by_name, "gitsigns")
  end
  if package.loaded["treesitter-context"] then pcall(function() require("treesitter-context").disable() end) end
end

local function directory_snapshot()
  return {
    global = vim.fn.getcwd(-1, -1),
    tab = vim.fn.haslocaldir(-1, 0) == 1 and vim.fn.getcwd(-1, 0) or nil,
    window = vim.fn.haslocaldir() == 1 and vim.fn.getcwd() or nil,
  }
end

local function restore_directories(previous)
  local ok, err = pcall(function()
    vim.cmd("noautocmd cd " .. vim.fn.fnameescape(previous.global))
    if previous.tab then vim.cmd("noautocmd tcd " .. vim.fn.fnameescape(previous.tab)) end
    if previous.window then vim.cmd("noautocmd lcd " .. vim.fn.fnameescape(previous.window)) end
  end)
  if not ok then
    enter_global_quarantine()
    notify("workspace_restart_failed", tostring(err))
  end
end

local function transition_workspace(target_cwd, previous)
  if has_modified_buffers() then return false, "Save your modified buffers before changing workspaces" end
  if require("core.workspace_tabs").session_is_mixed() then
    return false, "Close worktree tabs and their buffers before changing workspaces"
  end
  local session_saved, session_error = save_workspace_session()
  if not session_saved then return false, session_error end

  enter_global_quarantine()
  vim.schedule(function()
    local changed, change_error = M.set_current_dir_for_restart(target_cwd)
    if not changed then
      restore_directories(previous)
      notify("workspace_restart_failed", change_error)
      return
    end
    if not restart() then restore_directories(previous) end
  end)
  return true
end

-- DirChangedPre cannot cancel :cd, :tcd or :lcd. Undo a refused change
-- synchronously before consumers of DirChanged can run in the wrong directory.
local function register_directory_boundary()
  local group = vim.api.nvim_create_augroup("WorkspaceSecurityDirectory", { clear = true })
  local rollback
  vim.api.nvim_create_autocmd("DirChangedPre", {
    group = group,
    callback = function(args)
      rollback = nil
      if testing or managed_directory_change or vim.v.event.changed_window then return end
      local requested = normalize(args.file)
      local current = M.current_root()
      if M.workspace_for_path(requested, current) == current then return end
      local previous = directory_snapshot()
      local allowed, reason = transition_workspace(requested, previous)
      if not allowed then
        rollback = previous
        notify("workspace_change_blocked", reason)
      end
    end,
  })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      if not rollback then return end
      local previous = rollback
      rollback = nil
      restore_directories(previous)
    end,
  })
end

local function register_buffer_boundary()
  -- An isolated child checks its own trust boundary. If that check still
  -- rejects the launch file, stop after quarantine instead of spawning again.
  local isolated_file = vim.env.NVIM_WORKSPACE_ISOLATED_FILE
  vim.env.NVIM_WORKSPACE_ISOLATED_FILE = nil
  vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = vim.api.nvim_create_augroup("WorkspaceSecurityBuffer", { clear = true }),
    callback = function(args)
      local path = args.file
      if type(path) ~= "string" or path == "" then return end
      if path:match("^file://") then
        local decoded, file_path = pcall(vim.uri_to_fname, path)
        if not decoded then return end
        path = file_path
      elseif path:match("^[%a][%w+.-]*://") then
        return
      end

      local fullpath = normalize(path)
      local repeated_launch = isolated_file and normalize_file_path(fullpath) == normalize_file_path(isolated_file)
      if repeated_launch then isolated_file = nil end
      if pending_launch_path and normalize_file_path(fullpath) == normalize_file_path(pending_launch_path) then
        local target_cwd = pending_launch_cwd
        pending_launch_path, pending_launch_cwd = nil, nil
        local function align_cwd()
          managed_directory_change = true
          local changed, change_error = pcall(vim.api.nvim_set_current_dir, target_cwd)
          managed_directory_change = false
          if not changed then notify("workspace_restart_failed", tostring(change_error)) end
        end
        if args.event == "BufReadPre" then
          -- Changing cwd directly inside *ReadPre raises E201. Register this
          -- before later BufReadPre callbacks load project tooling so the
          -- matching BufReadPost alignment still runs before they attach.
          vim.api.nvim_create_autocmd("BufReadPost", {
            group = "WorkspaceSecurityBuffer",
            buf = args.buf,
            once = true,
            callback = align_cwd,
          })
        else
          vim.schedule(align_cwd)
        end
      end
      if testing then return end
      local current_root = M.current_root()
      if is_internal_runtime_path(fullpath) then
        vim.b[args.buf].workspace_security_root = current_root
        vim.b[args.buf].workspace_security_internal = true
        return
      end
      if M.is_git_editor_artifact(fullpath, current_root) then
        protect_git_editor_artifact(args.buf)
        return
      end
      local target_root = M.workspace_for_path(fullpath, current_root)
      if target_root == current_root then
        vim.b[args.buf].workspace_security_root = target_root
        return
      end
      local source = vim.fn.bufnr("#")
      quarantine_buffer(args.buf)
      if args.event == "BufNewFile" then
        redirect_buffer(args.buf, source, fullpath, target_root, repeated_launch)
      else
        vim.api.nvim_create_autocmd("BufReadPost", {
          buf = args.buf,
          once = true,
          callback = function() redirect_buffer(args.buf, source, fullpath, target_root, repeated_launch) end,
        })
      end
    end,
  })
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
  return with_database_lock(path, function()
    -- Re-read only after taking the lock so simultaneous Neovim instances
    -- merge their changes instead of overwriting an earlier snapshot.
    local database = read_database(path)
    database.workspaces[root] = trusted and true or nil
    return write_database(path, database)
  end)
end

---List canonical paths currently held in the persistent trust database.
---@param path? string
---@return string[]
function M.list_persistent_trust(path)
  local workspaces = read_database(path or database_path()).workspaces
  local paths = {}
  for root, trusted in pairs(workspaces) do
    if trusted == true then paths[#paths + 1] = root end
  end
  table.sort(paths)
  return paths
end

local function classify(root, opts, trusted_for_session)
  opts = opts or {}
  if testing then return "trusted", "test" end
  if vim.env[safe_env] == root then return "safe", "forced" end
  if trusted_for_session then return "trusted", "session" end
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
  -- Remove the path-valued handoff used by the previous implementation so
  -- upgraded sessions cannot leak it to subsequently spawned children.
  vim.env.NVIM_WORKSPACE_TRUST_ONCE = nil
  local restart_cwd = vim.env[restart_cwd_env]
  vim.env[restart_cwd_env] = nil
  local prefer_cwd = type(restart_cwd) == "string"
    and restart_cwd ~= ""
    and normalize(restart_cwd) == normalize(vim.fn.getcwd())
  pending_launch_path, pending_launch_cwd = nil, nil
  M.root = opts.root and M.resolve_root(opts.root) or launch_root(prefer_cwd)
  local trusted_for_session = session_trust.consume(M.root)
  M.mode, M.reason = classify(M.root, opts, trusted_for_session)
  trusted_roots = {}
  if M.mode == "trusted" then trusted_roots[M.root] = M.reason end
  vim.g.workspace_safe_mode = M.mode == "safe"

  if M.mode == "safe" then
    -- These built-in project inputs are useful in trusted workspaces, but safe
    -- mode keeps the initial file read as small and inert as practical.
    vim.o.modeline = false
    vim.g.editorconfig = false
  end
  require("core.workspace_tabs").initialize(M.root, {
    workspace_for_path = M.workspace_for_path,
    set_tab_dir = function(path, root) return M.set_tab_dir(path, root) end,
  })
  register_buffer_boundary()
  return M.mode
end

---@return boolean
function M.current_root()
  local ok, tabs = pcall(require, "core.workspace_tabs")
  return ok and tabs.root() or M.root
end

---@param root? string
---@return boolean
function M.is_trusted(root)
  root = normalize(root or M.current_root() or M.root)
  if M.mode ~= "trusted" then return false end
  return root == M.root or trusted_roots[root] ~= nil
end

---@return boolean
function M.is_safe() return not M.is_trusted() end

---@param root string
---@return boolean
function M.is_root_trusted(root)
  root = normalize(root)
  return testing or M.is_trusted(root) or (vim.env[safe_env] ~= root and M.is_persistently_trusted(root))
end

---Admit one exact workspace root into this already-trusted Neovim process.
---@param root string
---@param opts? { persist?: boolean, once?: boolean }
---@return boolean
---@return string|nil
function M.admit_root(root, opts)
  root = normalize(root)
  if M.mode ~= "trusted" then return false, "worktree tabs are disabled in Safe Mode" end
  if vim.env[safe_env] == root then return false, "target workspace is forced into Safe Mode" end
  if opts and opts.persist then
    local ok, err = M.set_persistent_trust(root, true)
    if not ok then return false, err end
    trusted_roots[root] = "persistent"
    return true, nil
  end
  if not M.is_root_trusted(root) and not (opts and opts.once) then return false, "target workspace is not trusted" end
  trusted_roots[root] = M.is_persistently_trusted(root) and "persistent" or "tab-session"
  return true, nil
end

---@param bufnr? integer
---@return boolean
function M.is_buffer_allowed(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].workspace_security_root or nil
  return M.is_trusted(root)
    and vim.api.nvim_buf_is_valid(bufnr)
    and vim.b[bufnr].workspace_security_quarantined ~= true
    and vim.b[bufnr].workspace_security_git_editor_artifact ~= true
end

---Block a project-capable action while preserving navigation/editing.
---@param feature? string
---@return boolean
function M.require_trusted(feature)
  if M.is_trusted() then return true end
  notify("workspace_action_blocked", feature or "This action")
  return false
end

restart = function(command, renew_session)
  local continuity_token
  local root = M.current_root()
  local reason = trusted_roots[root]
  if renew_session and (reason == "session" or reason == "tab-session") and M.is_trusted(root) then
    continuity_token = session_trust.issue(root)
    if not continuity_token then
      notify("workspace_trust_failed", "could not continue session trust across restart")
      return false
    end
  end

  -- Keep native :qall handling so unsaved work can be saved before retrying.
  local ex = "restart"
  if command and command ~= "" then ex = ex .. " " .. command end
  vim.env[restart_cwd_env] = normalize(vim.fn.getcwd())
  local ok, err = pcall(vim.cmd, ex)
  if not ok then
    vim.env[restart_cwd_env] = nil
    if continuity_token then session_trust.revoke(continuity_token) end
    notify("workspace_restart_failed", tostring(err))
    return false
  end
  return true
end

---Trust the current workspace for this Neovim UI session. Restarts routed
---through this module renew the single-use handoff without exporting path trust.
---@return boolean
function M.trust_once()
  local root = M.current_root()
  vim.env[safe_env] = nil
  local token, grant_error = session_trust.issue(root)
  if not token then
    notify("workspace_trust_failed", grant_error)
    return false
  end
  notify("workspace_trusted_once", vim.fn.fnamemodify(root, ":~"))
  local restarted = restart()
  if not restarted then session_trust.revoke(token) end
  return restarted
end

---Restart while preserving session-only trust through a fresh single-use grant.
---@param command? string
---@return boolean
function M.restart(command) return restart(command, true) end

---Persist trust for the current canonical workspace and restart.
---@return boolean
function M.trust_always()
  local root = M.current_root()
  local ok, err = M.set_persistent_trust(root, true)
  if not ok then
    notify("workspace_trust_failed", err)
    return false
  end
  vim.env[safe_env] = nil
  notify("workspace_trusted", vim.fn.fnamemodify(root, ":~"))
  return restart()
end

---Force safe mode for the current workspace without deleting persistent trust.
---@return boolean
function M.enter_safe_mode()
  vim.env[safe_env] = M.current_root()
  return restart()
end

---Forget persistent trust, force safe mode, and restart.
---@return boolean
function M.forget()
  local root = M.current_root()
  local ok, err = M.set_persistent_trust(root, false)
  if not ok then
    notify("workspace_trust_failed", err)
    return false
  end
  vim.env[safe_env] = root
  notify("workspace_forgotten", vim.fn.fnamemodify(root, ":~"))
  return restart()
end

local choices = {
  { label = "Open safely", action = function() end },
  { label = "Trust once & restart", action = M.trust_once },
  { label = "Always trust & restart", action = M.trust_always },
  -- This is an explicit user-selected exit, unlike the automatic UILeave
  -- cleanup.  The selection UI may own a modified scratch buffer, so a plain
  -- `qall` can fail with E37 even when no user file was edited.
  { label = "Quit", action = function() vim.cmd({ cmd = "qall", bang = true }) end },
}

function M.prompt()
  if M.is_trusted() or #vim.api.nvim_list_uis() == 0 then return end
  local display = vim.fn.fnamemodify(M.current_root(), ":~")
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

---Open the persistent trust manager.
---@param opts? {
---  database?: string,
---  select?: fun(items: any[], opts: table, callback: function),
---  notify?: fun(key: string, detail?: string),
---  restart?: function,
---}
function M.open_trust_list(opts)
  opts = opts or {}
  local paths = M.list_persistent_trust(opts.database)
  local notify_user = opts.notify or notify
  local select = opts.select or vim.ui.select
  if #paths == 0 then
    notify_user("workspace_trust_empty")
    return
  end

  select(paths, {
    prompt = "Trusted workspaces · select one to forget",
    format_item = function(path)
      local label = vim.fn.fnamemodify(path, ":~")
      return path == M.current_root() and (label .. "  [current]") or label
    end,
  }, function(path)
    if not path then return end
    select({ "Forget", "Cancel" }, {
      prompt = "Forget workspace trust? · " .. vim.fn.fnamemodify(path, ":~"),
    }, function(action)
      if action ~= "Forget" then return end
      local ok, err = M.set_persistent_trust(path, false, opts.database)
      if not ok then
        notify_user("workspace_trust_failed", err)
        return
      end

      notify_user("workspace_trust_removed", vim.fn.fnamemodify(path, ":~"))
      if path ~= M.current_root() then return end
      vim.env[safe_env] = path
      local restart_current = opts.restart or restart
      restart_current()
    end)
  end)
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

---Set a tab-local cwd after its exact workspace root has been admitted.
---@param path string
---@param root? string
---@return boolean
---@return string|nil
function M.set_tab_dir(path, root)
  path = normalize(path)
  root = normalize(root or M.resolve_root(path))
  if not M.is_trusted(root) then return false, "target workspace is not trusted" end
  if M.workspace_for_path(path, root) ~= root then return false, "target directory escaped its worktree" end
  managed_directory_change = true
  local ok, err = pcall(vim.cmd, "tcd " .. vim.fn.fnameescape(path))
  managed_directory_change = false
  if not ok then return false, tostring(err) end
  require("core.workspace_tabs").register(vim.api.nvim_get_current_tabpage(), root, path)
  return true, nil
end

function M.setup()
  vim.api.nvim_create_user_command("WorkspaceStatus", function()
    local status = M.is_trusted() and "trusted" or "safe"
    notify("workspace_status", ("%s · %s"):format(status, vim.fn.fnamemodify(M.current_root(), ":~")))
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
  vim.api.nvim_create_user_command("WorkspaceTrustList", M.open_trust_list, {
    desc = "List trusted workspaces and forget selected entries",
  })

  vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("WorkspaceSecurityPrompt", { clear = true }),
    callback = function() vim.schedule(M.prompt) end,
    once = true,
  })

  register_directory_boundary()
  require("core.workspace_tabs").setup({ security = M })
end

return M
