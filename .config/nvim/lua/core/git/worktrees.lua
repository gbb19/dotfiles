local M = {}

local session_restore_env = "NVIM_WORKTREE_SESSION_RESTORE"
local session_restore_captured = false
local pending_session_restore = false
local auto_name_words = {
  "badger",
  "birch",
  "coral",
  "falcon",
  "gecko",
  "heron",
  "juniper",
  "kestrel",
  "lotus",
  "maple",
  "otter",
  "panda",
  "raven",
  "shrike",
  "tiger",
  "willow",
}

---@class CoreGitWorktree
---@field path string
---@field head string|nil
---@field branch string|nil
---@field detached boolean
---@field bare boolean
---@field locked string|boolean|nil
---@field prunable string|boolean|nil
---@field primary boolean
---@field current boolean
---@field dirty boolean|nil
---@field ahead integer|nil
---@field behind integer|nil
---@field upstream string|nil
---@field status_loading boolean|nil
---@field status_error string|nil

---@class CoreGitWorktreeContext
---@field root string
---@field primary string
---@field common_dir string
---@field cwd string
---@field relative_cwd string
---@field worktrees CoreGitWorktree[]

local function git(args, cwd)
  local command = { "git" }
  vim.list_extend(command, args)
  return vim.system(command, { cwd = cwd, text = true }):wait()
end

local function git_async(args, cwd, callback)
  local command = { "git" }
  vim.list_extend(command, args)
  local ok, process = pcall(vim.system, command, { cwd = cwd, text = true }, vim.schedule_wrap(callback))
  if not ok then
    vim.schedule(function() callback({ code = -1, stdout = "", stderr = tostring(process) }) end)
    return nil
  end
  return process
end

local function result_error(result)
  local detail = vim.trim(result.stderr or "")
  if detail == "" then detail = vim.trim(result.stdout or "") end
  return detail ~= "" and detail or ("git exited with status %d"):format(result.code)
end

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

---Resolve the primary checkout of a linked worktree without invoking Git.
---Only the standard `<common>/.git/worktrees/<name>` layout is accepted.
---@param cwd? string
---@return string|nil
---@return string|nil
function M.safe_primary(cwd)
  local root = require("core.workspace_security").resolve_root(cwd or vim.fn.getcwd())
  local dotgit = vim.fs.joinpath(root, ".git")
  local stat = vim.uv.fs_stat(dotgit)
  if not stat then return nil, "workspace has no .git metadata" end
  if stat.type == "directory" then return root, nil end
  if stat.type ~= "file" then return nil, "unsupported .git metadata" end

  local file = io.open(dotgit, "rb")
  if not file then return nil, "could not read .git metadata" end
  local line = file:read("*l")
  file:close()
  local gitdir = line and line:match("^gitdir:%s*(.+)%s*$")
  if not gitdir then return nil, "invalid linked-worktree metadata" end
  local absolute = gitdir:sub(1, 1) == "/" or gitdir:match("^%a:[/\\]") ~= nil or gitdir:sub(1, 2) == "\\\\"
  if not absolute then gitdir = vim.fs.joinpath(root, gitdir) end
  gitdir = normalize(gitdir)

  local worktrees_dir = vim.fs.dirname(gitdir)
  local common_dir = vim.fs.dirname(worktrees_dir)
  if vim.fs.basename(worktrees_dir) ~= "worktrees" or vim.fs.basename(common_dir) ~= ".git" then
    return nil, "linked-worktree metadata points outside the standard Git layout"
  end

  local primary = normalize(vim.fs.dirname(common_dir))
  local primary_git = normalize(vim.fs.joinpath(primary, ".git"))
  if primary_git ~= common_dir or not vim.uv.fs_stat(primary_git) then
    return nil, "could not validate the primary checkout"
  end
  return primary, nil
end

---Parse the NUL-delimited output from `git worktree list --porcelain -z`.
---@param output string
---@return CoreGitWorktree[]
function M.parse_porcelain(output)
  local items = {}
  local item = nil

  local function finish()
    if not item then return end
    item.detached = item.detached or false
    item.bare = item.bare or false
    items[#items + 1] = item
    item = nil
  end

  for _, field in ipairs(vim.split(output, "\0", { plain = true })) do
    if field == "" then
      finish()
    else
      local key, value = field:match("^(%S+)%s?(.*)$")
      if key == "worktree" then
        finish()
        item = { path = normalize(value) }
      elseif item and key == "HEAD" then
        item.head = value
      elseif item and key == "branch" then
        item.branch = value:gsub("^refs/heads/", "")
      elseif item and key == "detached" then
        item.detached = true
      elseif item and key == "bare" then
        item.bare = true
      elseif item and (key == "locked" or key == "prunable") then
        item[key] = value ~= "" and value or true
      end
    end
  end
  finish()
  return items
end

local function build_context(cwd, root, common_output, list_output)
  local worktrees = M.parse_porcelain(list_output)
  if #worktrees == 0 then return nil, "git returned no worktrees" end

  local primary = worktrees[1].path
  for index, item in ipairs(worktrees) do
    item.primary = index == 1
    item.current = item.path == root
  end

  local relative = vim.fs.relpath(root, cwd)
  if not relative or relative:match("^%.%.[/\\]") then relative = "." end

  return {
    root = root,
    primary = primary,
    common_dir = normalize(vim.trim(common_output)),
    cwd = cwd,
    relative_cwd = relative == "" and "." or relative,
    worktrees = worktrees,
  },
    nil
end

---Resolve the current worktree, primary worktree, and cwd relative to its root.
---@param cwd? string
---@return CoreGitWorktreeContext|nil
---@return string|nil
function M.context(cwd)
  cwd = normalize(cwd or vim.fn.getcwd())
  local root_result = git({ "rev-parse", "--show-toplevel" }, cwd)
  if root_result.code ~= 0 then return nil, result_error(root_result) end
  local root = normalize(vim.trim(root_result.stdout))

  local common_result = git({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, root)
  if common_result.code ~= 0 then return nil, result_error(common_result) end

  local list_result = git({ "worktree", "list", "--porcelain", "-z" }, root)
  if list_result.code ~= 0 then return nil, result_error(list_result) end
  return build_context(cwd, root, common_result.stdout, list_result.stdout)
end

---Resolve worktree context without blocking Neovim's UI.
---@param cwd? string
---@param callback fun(context: CoreGitWorktreeContext|nil, error?: string)
---@return fun() cancel
function M.context_async(cwd, callback)
  cwd = normalize(cwd or vim.fn.getcwd())
  local cancelled = false
  local finished = false
  local active_process

  local function cancel()
    if cancelled or finished then return end
    cancelled = true
    local process = active_process
    active_process = nil
    if process and type(process.kill) == "function" then pcall(process.kill, process, 15) end
  end

  local function finish(context, error)
    if cancelled or finished then return end
    finished = true
    active_process = nil
    callback(context, error)
  end

  local function run(args, command_cwd, on_result)
    local process
    process = git_async(args, command_cwd, function(result)
      if cancelled or finished or active_process ~= process then return end
      active_process = nil
      on_result(result)
    end)
    active_process = process
  end

  run({ "rev-parse", "--show-toplevel" }, cwd, function(root_result)
    if root_result.code ~= 0 then
      finish(nil, result_error(root_result))
      return
    end
    local root = normalize(vim.trim(root_result.stdout))

    run({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, root, function(common_result)
      if common_result.code ~= 0 then
        finish(nil, result_error(common_result))
        return
      end

      run({ "worktree", "list", "--porcelain", "-z" }, root, function(list_result)
        if list_result.code ~= 0 then
          finish(nil, result_error(list_result))
          return
        end
        local context, error = build_context(cwd, root, common_result.stdout, list_result.stdout)
        finish(context, error)
      end)
    end)
  end)
  return cancel
end

---Return the equivalent workspace directory inside a target worktree.
---@param worktree CoreGitWorktree
---@param context CoreGitWorktreeContext
---@return string
function M.workspace_path(worktree, context)
  if context.relative_cwd == "." then return worktree.path end
  local candidate = vim.fs.joinpath(worktree.path, context.relative_cwd)
  return vim.fn.isdirectory(candidate) == 1 and candidate or worktree.path
end

---Return the user-facing directory name of a worktree.
---@param worktree CoreGitWorktree
---@return string
function M.display_name(worktree)
  if worktree.primary then return "primary" end
  local path = vim.fs.normalize(worktree.path)
  local name = vim.fs.basename(path)
  local primary_dir = M.safe_primary(path)
  if primary_dir then
    local prefix = vim.fs.basename(primary_dir) .. "-"
    if name:sub(1, #prefix) == prefix then return name:sub(#prefix + 1) end
  end
  return name
end

local function ensure_local_exclude(_context) return true, nil end

local function find_branch(context, branch)
  for _, item in ipairs(context.worktrees) do
    if item.branch == branch then return item end
  end
end

local function ref_exists(context, ref)
  return git({ "show-ref", "--verify", "--quiet", ref }, context.primary).code == 0
end

local function is_container()
  if
    vim.env.CONTAINER ~= nil
    or vim.env.DEVCONTAINER ~= nil
    or vim.env.REMOTE_CONTAINERS_IPC ~= nil
    or vim.env.DOCKER_CONTAINER ~= nil
  then
    return true
  end
  if vim.uv.fs_stat("/.dockerenv") ~= nil or vim.uv.fs_stat("/run/.containerenv") ~= nil then return true end
  return false
end

local function get_worktree_base_dir(context)
  local parent = vim.fs.dirname(context.primary)
  local home = vim.uv.os_homedir() or vim.fn.expand("~")

  local parent_writable = true
  if vim.uv.fs_access then parent_writable = vim.uv.fs_access(parent, "w") end

  if is_container() or not parent_writable then return vim.fs.joinpath(home, "worktree") end
  return parent
end

local function name_path(context, name)
  local base_dir = get_worktree_base_dir(context)
  local repo_name = vim.fs.basename(context.primary)
  local prefix = repo_name .. "-"
  if name:sub(1, #prefix) == prefix then return vim.fs.joinpath(base_dir, name) end
  return vim.fs.joinpath(base_dir, prefix .. name)
end

local function path_is_taken(context, path)
  local candidate = normalize(path)
  for _, worktree in ipairs(context.worktrees) do
    if normalize(worktree.path) == candidate then return true end
  end
  return vim.uv.fs_stat(path) ~= nil
end

---Validate a user-facing worktree directory name.
---@param name string
---@return string|nil
---@return string|nil
function M.validate_name(name)
  name = vim.trim(name or "")
  if name == "" then return nil, "worktree name is empty" end
  if #name > 32 then return nil, "worktree name must be 32 characters or fewer" end
  if not name:match("^[%a%d][%a%d._-]*$") then
    return nil, "worktree name may only contain letters, numbers, dots, underscores, and hyphens"
  end
  return name, nil
end

---Suggest a short branch-independent name that is unused in this repository.
---@param context CoreGitWorktreeContext
---@return string
function M.suggest_name(context)
  for _ = 1, 512 do
    local word = auto_name_words[(vim.fn.rand() % #auto_name_words) + 1]
    local name = ("%s%02d"):format(word, vim.fn.rand() % 100)
    if not path_is_taken(context, name_path(context, name)) then return name end
  end

  local index = 1
  while true do
    local name = ("worktree%02d"):format(index)
    if not path_is_taken(context, name_path(context, name)) then return name end
    index = index + 1
  end
end

---Create or resolve a worktree according to an explicit branch mode.
---@param branch string
---@param context CoreGitWorktreeContext
---@param opts? { mode?: "auto"|"existing"|"new", name?: string, base?: string }
---@return CoreGitWorktree|nil
---@return string|nil
---@return boolean|nil created_worktree
function M.add(branch, context, opts)
  branch = vim.trim(branch or "")
  if branch == "" then return nil, "branch name is empty" end
  local mode = opts and opts.mode or "auto"
  if mode ~= "auto" and mode ~= "existing" and mode ~= "new" then
    return nil, ("invalid worktree branch mode: %s"):format(mode)
  end

  local refreshed, refresh_error = M.context(context.cwd)
  if not refreshed then return nil, refresh_error end
  context = refreshed

  local existing = find_branch(context, branch)
  if existing then
    if mode == "new" then return nil, ("branch already exists: %s"):format(branch) end
    return existing, nil, false
  end

  local remote_ref = "refs/remotes/" .. branch
  local is_remote = ref_exists(context, remote_ref)
  local local_branch = branch
  if is_remote then
    local_branch = branch:match("^[^/]+/(.+)$") or branch
    existing = find_branch(context, local_branch)
    if existing then
      if mode == "new" then return nil, ("branch already exists: %s"):format(local_branch) end
      return existing, nil, false
    end
  end

  local check = git({ "check-ref-format", "--branch", local_branch }, context.primary)
  if check.code ~= 0 then return nil, result_error(check) end
  local is_local = ref_exists(context, "refs/heads/" .. local_branch)
  local base = vim.trim((opts and opts.base) or "HEAD")

  if mode == "new" and (is_local or is_remote) then return nil, ("branch already exists: %s"):format(local_branch) end
  if mode == "existing" and not is_local and not is_remote then
    return nil, ("branch does not exist: %s"):format(branch)
  end
  if not is_local and not is_remote then
    if base == "" then return nil, "base revision is empty" end
    local base_check = git({ "rev-parse", "--verify", "--quiet", base .. "^{commit}" }, context.primary)
    if base_check.code ~= 0 then return nil, ("base revision does not exist: %s"):format(base) end
  end

  local excluded, exclude_error = ensure_local_exclude(context)
  if not excluded then return nil, exclude_error end

  local requested_name = opts and opts.name
  local name, name_error
  if requested_name == nil then
    name = M.suggest_name(context)
  else
    name, name_error = M.validate_name(requested_name)
    if not name then return nil, name_error end
  end

  local path = name_path(context, name)
  if path_is_taken(context, path) then return nil, ("worktree name already exists: %s"):format(name) end
  vim.fn.mkdir(vim.fs.dirname(path), "p")

  local args = { "worktree", "add" }
  if is_local then
    vim.list_extend(args, { path, local_branch })
  elseif is_remote then
    vim.list_extend(args, { "--track", "-b", local_branch, path, branch })
  else
    vim.list_extend(args, { "-b", local_branch, path, base })
  end

  local result = git(args, context.primary)
  if result.code ~= 0 then return nil, result_error(result) end

  refreshed, refresh_error = M.context(context.cwd)
  if not refreshed then return nil, refresh_error end
  return find_branch(refreshed, local_branch), nil, true
end

---Create or resolve a worktree without blocking Neovim's UI.
---@param branch string
---@param context CoreGitWorktreeContext
---@param opts? {
---  mode?: "auto"|"existing"|"new",
---  name?: string,
---  base?: string,
---  on_progress?: fun(stage: "refresh"|"validate"|"create"|"finalize", detail?: string),
---}
---@param callback fun(worktree: CoreGitWorktree|nil, error?: string, created_worktree?: boolean)
---@return boolean started
function M.add_async(branch, context, opts, callback)
  branch = vim.trim(branch or "")
  opts = opts or {}

  local function finish(worktree, err, created) callback(worktree, err, created) end
  local function reject(message)
    vim.schedule(function() finish(nil, message, nil) end)
    return false
  end
  local function progress(stage, detail)
    if opts.on_progress then pcall(opts.on_progress, stage, detail) end
  end

  if branch == "" then return reject("branch name is empty") end
  local mode = opts.mode or "auto"
  if mode ~= "auto" and mode ~= "existing" and mode ~= "new" then
    return reject(("invalid worktree branch mode: %s"):format(mode))
  end

  progress("refresh")
  M.context_async(context.cwd, function(refreshed, refresh_error)
    if not refreshed then
      finish(nil, refresh_error, nil)
      return
    end
    context = refreshed

    local existing = find_branch(context, branch)
    if existing then
      if mode == "new" then
        finish(nil, ("branch already exists: %s"):format(branch), nil)
      else
        finish(existing, nil, false)
      end
      return
    end

    progress("validate", branch)
    git_async({ "show-ref", "--verify", "--quiet", "refs/remotes/" .. branch }, context.primary, function(remote)
      local is_remote = remote.code == 0
      local local_branch = is_remote and (branch:match("^[^/]+/(.+)$") or branch) or branch
      existing = find_branch(context, local_branch)
      if existing then
        if mode == "new" then
          finish(nil, ("branch already exists: %s"):format(local_branch), nil)
        else
          finish(existing, nil, false)
        end
        return
      end

      git_async({ "check-ref-format", "--branch", local_branch }, context.primary, function(check)
        if check.code ~= 0 then
          finish(nil, result_error(check), nil)
          return
        end

        git_async(
          { "show-ref", "--verify", "--quiet", "refs/heads/" .. local_branch },
          context.primary,
          function(local_ref)
            local is_local = local_ref.code == 0
            if mode == "new" and (is_local or is_remote) then
              finish(nil, ("branch already exists: %s"):format(local_branch), nil)
              return
            end
            if mode == "existing" and not is_local and not is_remote then
              finish(nil, ("branch does not exist: %s"):format(branch), nil)
              return
            end

            local base = vim.trim(opts.base or "HEAD")
            local function create()
              local excluded, exclude_error = ensure_local_exclude(context)
              if not excluded then
                finish(nil, exclude_error, nil)
                return
              end

              local name, name_error
              if opts.name == nil then
                name = M.suggest_name(context)
              else
                name, name_error = M.validate_name(opts.name)
                if not name then
                  finish(nil, name_error, nil)
                  return
                end
              end

              local path = name_path(context, name)
              if path_is_taken(context, path) then
                finish(nil, ("worktree name already exists: %s"):format(name), nil)
                return
              end
              vim.fn.mkdir(vim.fs.dirname(path), "p")

              local args = { "worktree", "add" }
              if is_local then
                vim.list_extend(args, { path, local_branch })
              elseif is_remote then
                vim.list_extend(args, { "--track", "-b", local_branch, path, branch })
              else
                vim.list_extend(args, { "-b", local_branch, path, base })
              end

              progress("create", name)
              git_async(args, context.primary, function(result)
                if result.code ~= 0 then
                  finish(nil, result_error(result), nil)
                  return
                end

                progress("finalize", name)
                M.context_async(context.cwd, function(final_context, final_error)
                  if not final_context then
                    finish(nil, final_error, nil)
                    return
                  end
                  local created = find_branch(final_context, local_branch)
                  if not created then
                    finish(nil, "created worktree was missing from the refreshed Git state", nil)
                    return
                  end
                  finish(created, nil, true)
                end)
              end)
            end

            if is_local or is_remote then
              create()
              return
            end
            if base == "" then
              finish(nil, "base revision is empty", nil)
              return
            end
            git_async({ "rev-parse", "--verify", "--quiet", base .. "^{commit}" }, context.primary, function(base_check)
              if base_check.code ~= 0 then
                finish(nil, ("base revision does not exist: %s"):format(base), nil)
                return
              end
              create()
            end)
          end
        )
      end)
    end)
  end)
  return true
end

---Parse `git status --porcelain=v2 --branch` for picker status.
---@param output string
---@return { dirty: boolean, ahead: integer|nil, behind: integer|nil, upstream: string|nil }
function M.parse_status(output)
  local status = { dirty = false }
  for _, line in ipairs(vim.split(output or "", "\n", { plain = true })) do
    local upstream = line:match("^# branch%.upstream (.+)$")
    if upstream then status.upstream = upstream end
    local ahead, behind = line:match("^# branch%.ab %+(%d+) %-(%d+)$")
    if ahead then
      status.ahead = tonumber(ahead)
      status.behind = tonumber(behind)
    elseif line ~= "" and not line:match("^# ") then
      status.dirty = true
    end
  end
  return status
end

---Read one worktree's dirty and upstream divergence status asynchronously.
---@param worktree CoreGitWorktree
---@param callback fun(status: table|nil, error?: string)
---@return vim.SystemObj|nil
function M.status_async(worktree, callback)
  return git_async(
    { "status", "--porcelain=v2", "--branch", "--untracked-files=normal" },
    worktree.path,
    function(result)
      if result.code ~= 0 then
        callback(nil, result_error(result))
        return
      end
      callback(M.parse_status(result.stdout or ""), nil)
    end
  )
end

---Populate picker status for all worktrees with bounded concurrency.
---@param context CoreGitWorktreeContext
---@param on_update? fun(worktree: CoreGitWorktree)
---@param on_complete? fun()
---@return fun() cancel
function M.statuses_async(context, on_update, on_complete)
  local cancelled = false
  local next_index = 1
  local running = 0
  local finished = 0
  local processes = {}
  local limit = 4
  for _, worktree in ipairs(context.worktrees) do
    worktree.status_loading = true
    worktree.status_error = nil
    worktree.dirty = nil
    worktree.ahead = nil
    worktree.behind = nil
    worktree.upstream = nil
  end

  local launch
  launch = function()
    if cancelled then return end
    while running < limit and next_index <= #context.worktrees do
      local worktree = context.worktrees[next_index]
      next_index = next_index + 1
      running = running + 1
      local process
      process = M.status_async(worktree, function(status, err)
        if process then processes[process] = nil end
        running = running - 1
        if cancelled then return end

        worktree.status_loading = false
        worktree.status_error = err
        if status then
          worktree.dirty = status.dirty
          worktree.ahead = status.ahead
          worktree.behind = status.behind
          worktree.upstream = status.upstream
        end
        finished = finished + 1
        if on_update then pcall(on_update, worktree) end
        if finished == #context.worktrees then
          if on_complete then pcall(on_complete) end
        else
          launch()
        end
      end)
      if process then processes[process] = true end
    end
    if #context.worktrees == 0 and on_complete then pcall(on_complete) end
  end

  launch()
  return function()
    cancelled = true
    for process in pairs(processes) do
      pcall(process.kill, process, 15)
    end
  end
end

---Fetch and prune remote refs without blocking Neovim.
---@param context CoreGitWorktreeContext
---@param callback fun(ok: boolean, error?: string)
---@return vim.SystemObj|nil
function M.fetch_async(context, callback)
  return git_async({ "fetch", "--all", "--prune" }, context.primary, function(result)
    if result.code ~= 0 then
      callback(false, result_error(result))
      return
    end
    callback(true, nil)
  end)
end

local function prune_lines(result)
  local lines = {}
  local output = table.concat({ result.stdout or "", result.stderr or "" }, "\n")
  for _, line in ipairs(vim.split(output, "\n", { plain = true })) do
    line = vim.trim(line)
    if line ~= "" then lines[#lines + 1] = line end
  end
  return lines
end

---Return exactly what Git would prune, without changing worktree metadata.
---@param context CoreGitWorktreeContext
---@param callback fun(lines: string[]|nil, error?: string)
---@return vim.SystemObj|nil
function M.prune_preview_async(context, callback)
  return git_async({ "worktree", "prune", "--dry-run", "--verbose" }, context.primary, function(result)
    if result.code ~= 0 then
      callback(nil, result_error(result))
      return
    end
    callback(prune_lines(result), nil)
  end)
end

---Prune only metadata Git currently considers expired and prunable.
---@param context CoreGitWorktreeContext
---@param callback fun(ok: boolean, lines_or_error: string[]|string|nil)
---@return vim.SystemObj|nil
function M.prune_async(context, callback)
  return git_async({ "worktree", "prune", "--verbose" }, context.primary, function(result)
    if result.code ~= 0 then
      callback(false, result_error(result))
      return
    end
    callback(true, prune_lines(result))
  end)
end

---Return whether a worktree contains tracked or untracked changes.
---@param worktree CoreGitWorktree
---@return boolean|nil
---@return string|nil
function M.is_dirty(worktree)
  local result = git({ "status", "--porcelain" }, worktree.path)
  if result.code ~= 0 then return nil, result_error(result) end
  return vim.trim(result.stdout) ~= "", nil
end

---Remove a clean, non-primary, inactive worktree. The branch is preserved.
---@param worktree CoreGitWorktree
---@param context CoreGitWorktreeContext
---@return boolean
---@return string|nil
function M.remove(worktree, context)
  if worktree.primary then return false, "the primary worktree cannot be removed" end
  if worktree.current then return false, "cannot remove the active worktree" end

  local dirty, dirty_error = M.is_dirty(worktree)
  if dirty == nil then return false, dirty_error end
  if dirty then return false, "worktree has uncommitted changes" end

  local result = git({ "worktree", "remove", worktree.path }, context.primary)
  if result.code ~= 0 then return false, result_error(result) end
  return true, nil
end

---Remove a clean, non-primary, inactive worktree without blocking Neovim's UI.
---@param worktree CoreGitWorktree
---@param context CoreGitWorktreeContext
---@param callback fun(ok: boolean, error?: string)
---@param on_progress? fun(stage: "check"|"remove")
---@return boolean started
function M.remove_async(worktree, context, callback, on_progress)
  local function reject(message)
    vim.schedule(function() callback(false, message) end)
    return false
  end
  local function progress(stage)
    if on_progress then pcall(on_progress, stage) end
  end

  if worktree.primary then return reject("the primary worktree cannot be removed") end
  if worktree.current then return reject("cannot remove the active worktree") end

  progress("check")
  git_async({ "status", "--porcelain" }, worktree.path, function(status)
    if status.code ~= 0 then
      callback(false, result_error(status))
      return
    end
    if vim.trim(status.stdout or "") ~= "" then
      callback(false, "worktree has uncommitted changes")
      return
    end

    progress("remove")
    git_async({ "worktree", "remove", worktree.path }, context.primary, function(result)
      if result.code ~= 0 then
        callback(false, result_error(result))
        return
      end
      callback(true, nil)
    end)
  end)
  return true
end

---Return whether this Neovim supports native server restart.
---@return boolean
function M.restart_available() return vim.fn.exists(":restart") == 2 end

---Consume a matching one-shot request to restore the target worktree session.
---@param cwd? string
---@return boolean
function M.consume_session_restore_request(cwd)
  local requested = vim.env[session_restore_env]
  vim.env[session_restore_env] = nil
  return type(requested) == "string" and requested ~= "" and normalize(requested) == normalize(cwd or vim.fn.getcwd())
end

---Capture the request during startup so Safe Mode cannot leak it to children.
---@param cwd? string
---@return boolean
function M.capture_session_restore_request(cwd)
  if not session_restore_captured then
    pending_session_restore = M.consume_session_restore_request(cwd)
    session_restore_captured = true
  end
  return pending_session_restore
end

---Take the captured startup request exactly once when workspace sessions are ready.
---@return boolean
function M.take_session_restore_request()
  if not session_restore_captured then M.capture_session_restore_request() end
  local requested = pending_session_restore
  pending_session_restore = false
  return requested
end

local function has_modified_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].modified then
      return true
    end
  end
  return false
end

local function save_workspace_session() return require("core.workspace_session").save({ quiet = true }) end

---Change cwd and restart the Neovim server while the terminal UI stays attached.
---@param target string
---@param opts? { restore_session?: boolean }
---@return boolean
---@return string|nil
function M.jump(target, opts)
  if not M.restart_available() then return false, "native :restart requires Neovim 0.12 or newer" end
  if vim.fn.isdirectory(target) ~= 1 then return false, "target directory does not exist" end
  if require("core.workspace_tabs").session_is_mixed() then
    return false, "close worktree tabs and their buffers before restarting into another worktree"
  end
  if has_modified_buffers() then return false, "save or discard modified buffers before switching worktrees" end

  -- Save against the canonical source root before changing process cwd.
  local session_saved, session_error = save_workspace_session()
  if not session_saved then return false, session_error end

  local previous_cwd = vim.fn.getcwd()
  local normalized_target = normalize(target)
  local previous_restore_request = vim.env[session_restore_env]
  if opts and opts.restore_session then vim.env[session_restore_env] = normalized_target end
  local cwd_ok, cwd_error = require("core.workspace_security").set_current_dir_for_restart(normalized_target)
  if not cwd_ok then
    vim.env[session_restore_env] = previous_restore_request
    return false, tostring(cwd_error)
  end

  local restart_ok, restart_error = pcall(vim.cmd, "restart!")
  if not restart_ok then
    pcall(vim.api.nvim_set_current_dir, previous_cwd)
    vim.env[session_restore_env] = previous_restore_request
    return false, tostring(restart_error)
  end
  return true, nil
end

return M
