local M = {}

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

local function reject(callback, message)
  vim.schedule(function() callback(false, message) end)
  return false
end

local function has_modified_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].modified then return true end
  end
  return false
end

local function with_valid_name(name, root, callback)
  name = vim.trim(name or "")
  if name == "" then
    vim.schedule(function() callback(nil, "branch name is empty") end)
    return
  end
  git_async({ "check-ref-format", "--branch", name }, root, function(result)
    if result.code ~= 0 then
      callback(nil, result_error(result))
      return
    end
    callback(name, nil)
  end)
end

---@class CoreGitBranch
---@field text string
---@field branch string
---@field commit string
---@field is_remote boolean
---@field cwd string|nil
---@field current boolean
---@field ahead integer|nil
---@field behind integer|nil
---@field gone boolean|nil
---@field worktree? CoreGitWorktree

---Parse `git branch -vv` output without changing its input order.
---@param lines string[]
---@param root string|nil
---@return CoreGitBranch[]
function M.parse_local(lines, root)
  local items = {}
  for _, line in ipairs(lines) do
    if line ~= "" and not line:find("HEAD%s*%->") and not line:match("^%*%s+%(HEAD%s+detached") then
      local status, branch = line:match("^(.)%s+(%S+)")
      if branch then
        local status_str = line:match("%[%S+:%s*([^%]]+)%]")
        local ahead = status_str and status_str:match("ahead%s+(%d+)")
        local behind = status_str and status_str:match("behind%s+(%d+)")
        local gone = status_str == "gone"

        items[#items + 1] = {
          text = branch,
          branch = branch,
          commit = branch,
          is_remote = false,
          cwd = root,
          current = status == "*",
          ahead = ahead and tonumber(ahead) or nil,
          behind = behind and tonumber(behind) or nil,
          gone = gone,
        }
      end
    end
  end
  return items
end

---Parse `git branch -r` output without changing its input order.
---@param lines string[]
---@param root string|nil
---@return CoreGitBranch[]
function M.parse_remote(lines, root)
  local items = {}
  for _, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if trimmed ~= "" and not trimmed:find("HEAD%s*%->") then
      items[#items + 1] = {
        text = trimmed,
        branch = trimmed,
        commit = trimmed,
        is_remote = true,
        cwd = root,
        current = false,
      }
    end
  end
  return items
end

---Annotate local branches that are already attached to a worktree.
---@param branches CoreGitBranch[]
---@param worktrees CoreGitWorktree[]
---@return CoreGitBranch[]
function M.attach_worktrees(branches, worktrees)
  local attached = {}
  for _, worktree in ipairs(worktrees) do
    if worktree.branch then attached[worktree.branch] = worktree end
  end

  for _, branch in ipairs(branches) do
    branch.worktree = not branch.is_remote and attached[branch.branch] or nil
    if branch.worktree then branch.text = branch.text .. " " .. branch.worktree.path end
  end
  return branches
end

local function list_args()
  local local_args = {
    "-c",
    "core.quotepath=false",
    "branch",
    "--no-color",
    "-vv",
    "--sort=-committerdate",
  }
  local remote_args = {
    "-c",
    "core.quotepath=false",
    "branch",
    "--no-color",
    "-r",
    "--sort=-committerdate",
  }
  return local_args, remote_args
end

local function list_command(root, args)
  local command = { "git" }
  if root then vim.list_extend(command, { "-C", root }) end
  vim.list_extend(command, args)
  return command
end

local function output_lines(output) return vim.split(output or "", "\n", { plain = true, trimempty = true }) end

---List local branches followed by remote branches in Git's committer-date order.
---@param root string|nil
---@return CoreGitBranch[]
function M.list(root)
  local items = {}
  local local_args, remote_args = list_args()
  local local_command, remote_command = list_command(root, local_args), list_command(root, remote_args)
  local local_out = vim.fn.systemlist(local_command)
  if vim.v.shell_error == 0 then vim.list_extend(items, M.parse_local(local_out, root)) end

  local remote_out = vim.fn.systemlist(remote_command)
  if vim.v.shell_error == 0 then vim.list_extend(items, M.parse_remote(remote_out, root)) end

  return items
end

---List local branches followed by remote branches without blocking Neovim.
---@param root string|nil
---@param callback fun(items: CoreGitBranch[], error?: string)
---@return fun() cancel
function M.list_async(root, callback)
  local local_args, remote_args = list_args()
  local cancelled = false
  local finished = false
  local active_process
  local local_items = {}
  local local_error
  local local_succeeded = false

  local function cancel()
    if cancelled or finished then return end
    cancelled = true
    local process = active_process
    active_process = nil
    if process and type(process.kill) == "function" then pcall(process.kill, process, 15) end
  end

  local function finish(items, error)
    if cancelled or finished then return end
    finished = true
    active_process = nil
    callback(items, error)
  end

  local function run(command, on_result)
    local process
    process = git_async(command, root, function(result)
      if cancelled or finished or (active_process and active_process ~= process) then return end
      active_process = nil
      on_result(result)
    end)
    active_process = process
  end

  run(local_args, function(result)
    if result.code == 0 then
      local_succeeded = true
      local_items = M.parse_local(output_lines(result.stdout), root)
    else
      local_error = result_error(result)
    end

    run(remote_args, function(remote_result)
      local items = vim.deepcopy(local_items)
      local remote_error
      local remote_succeeded = remote_result.code == 0
      if remote_result.code == 0 then
        vim.list_extend(items, M.parse_remote(output_lines(remote_result.stdout), root))
      else
        remote_error = result_error(remote_result)
      end

      local error = (not local_succeeded and not remote_succeeded and (remote_error or local_error)) or nil
      finish(items, error)
    end)
  end)

  return cancel
end

local function switch_async(args, root, branch, callback)
  git_async(args, root, function(result)
    if result.code ~= 0 then
      callback(false, result_error(result))
      return
    end
    callback(true, nil, branch)
  end)
end

---Switch to a local branch, or create a local tracking branch for a remote ref.
---@param selected CoreGitBranch
---@param root string
---@param callback fun(ok: boolean, error?: string, branch?: string)
---@return boolean started
function M.checkout_async(selected, root, callback)
  if not selected or not selected.branch then return reject(callback, "select a branch first") end

  if not selected.is_remote then
    switch_async({ "switch", "--", selected.branch }, root, selected.branch, callback)
    return true
  end

  local local_name = selected.branch:match("^[^/]+/(.+)$")
  if not local_name then return reject(callback, "remote branch has no local branch name") end

  with_valid_name(local_name, root, function(valid_name, name_error)
    if not valid_name then
      callback(false, name_error)
      return
    end

    git_async({ "show-ref", "--verify", "--quiet", "refs/remotes/" .. selected.branch }, root, function(remote_ref)
      if remote_ref.code ~= 0 then
        callback(
          false,
          remote_ref.code == 1 and ("remote branch no longer exists: " .. selected.branch) or result_error(remote_ref)
        )
        return
      end

      git_async({ "show-ref", "--verify", "--quiet", "refs/heads/" .. valid_name }, root, function(local_ref)
        if local_ref.code == 0 then
          switch_async({ "switch", "--", valid_name }, root, valid_name, callback)
          return
        end
        if local_ref.code ~= 1 then
          callback(false, result_error(local_ref))
          return
        end
        if has_modified_buffers() then
          callback(false, "save or discard modified buffers before creating and checking out a branch")
          return
        end

        git_async({ "status", "--porcelain", "--untracked-files=normal" }, root, function(status)
          if status.code ~= 0 then
            callback(false, result_error(status))
            return
          end
          if vim.trim(status.stdout or "") ~= "" then
            callback(false, "current worktree has uncommitted changes")
            return
          end
          if has_modified_buffers() then
            callback(false, "save or discard modified buffers before creating and checking out a branch")
            return
          end

          switch_async({ "switch", "--track", "-c", valid_name, selected.branch }, root, valid_name, callback)
        end)
      end)
    end)
  end)
  return true
end

---Create and checkout a local branch from the selected local or remote base.
---@param name string
---@param base CoreGitBranch
---@param root string
---@param callback fun(ok: boolean, error?: string)
---@return boolean started
function M.create_async(name, base, root, callback)
  if not base or not base.branch then return reject(callback, "select a base branch first") end
  if has_modified_buffers() then
    return reject(callback, "save or discard modified buffers before creating and checking out a branch")
  end

  with_valid_name(name, root, function(valid_name, name_error)
    if not valid_name then
      callback(false, name_error)
      return
    end
    git_async({ "status", "--porcelain", "--untracked-files=normal" }, root, function(status)
      if status.code ~= 0 then
        callback(false, result_error(status))
        return
      end
      if vim.trim(status.stdout or "") ~= "" then
        callback(false, "current worktree has uncommitted changes")
        return
      end
      if has_modified_buffers() then
        callback(false, "save or discard modified buffers before creating and checking out a branch")
        return
      end

      local args = { "switch" }
      if base.is_remote then
        vim.list_extend(args, { "--track", "-c", valid_name, base.branch })
      else
        vim.list_extend(args, { "-c", valid_name, base.branch })
      end
      git_async(args, root, function(result)
        if result.code ~= 0 then
          callback(false, result_error(result))
          return
        end
        callback(true, nil)
      end)
    end)
  end)
  return true
end

---Rename a local branch, excluding branches attached to another worktree.
---@param branch CoreGitBranch
---@param name string
---@param root string
---@param callback fun(ok: boolean, error?: string)
---@return boolean started
function M.rename_async(branch, name, root, callback)
  if not branch or not branch.branch then return reject(callback, "select a local branch first") end
  if branch.is_remote then return reject(callback, "remote-tracking branches cannot be renamed here") end
  if branch.worktree and not branch.worktree.current then
    return reject(callback, "cannot rename a branch attached to another worktree")
  end

  with_valid_name(name, root, function(valid_name, name_error)
    if not valid_name then
      callback(false, name_error)
      return
    end
    if valid_name == branch.branch then
      callback(false, "new branch name matches the current name")
      return
    end
    git_async({ "branch", "-m", branch.branch, valid_name }, root, function(result)
      if result.code ~= 0 then
        callback(false, result_error(result))
        return
      end
      callback(true, nil)
    end)
  end)
  return true
end

---Delete an unattached local branch only when Git considers it fully merged.
---@param branch CoreGitBranch
---@param root string
---@param callback fun(ok: boolean, error?: string, reason?: "not_merged")
---@return boolean started
function M.delete_async(branch, root, callback)
  if not branch or not branch.branch then return reject(callback, "select a local branch first") end
  if branch.is_remote then return reject(callback, "remote-tracking branches cannot be deleted here") end
  if branch.current then return reject(callback, "cannot delete the current branch") end
  if branch.worktree then return reject(callback, "cannot delete a branch attached to a worktree") end

  git_async({ "branch", "-d", "--", branch.branch }, root, function(result)
    if result.code ~= 0 then
      local output = table.concat({ result.stderr or "", result.stdout or "" }, "\n")
      callback(false, result_error(result), output:find("not fully merged", 1, true) and "not_merged" or nil)
      return
    end
    callback(true, nil)
  end)
  return true
end

---List commits reachable only from the selected local branch.
---@param branch CoreGitBranch
---@param root string
---@param callback fun(commits: string[]|nil, error?: string)
---@return boolean started
function M.unique_commits_async(branch, root, callback)
  if not branch or not branch.branch then
    vim.schedule(function() callback(nil, "select a local branch first") end)
    return false
  end
  if branch.is_remote then
    vim.schedule(function() callback(nil, "remote-tracking branches cannot be archived here") end)
    return false
  end

  local branch_ref = "refs/heads/" .. branch.branch
  git_async({ "show-ref", "--verify", "--quiet", branch_ref }, root, function(exists)
    if exists.code ~= 0 then
      callback(nil, "branch no longer exists: " .. branch.branch)
      return
    end
    git_async(
      { "for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes", "refs/tags" },
      root,
      function(refs_result)
        if refs_result.code ~= 0 then
          callback(nil, result_error(refs_result))
          return
        end

        local args = { "log", "--oneline", "--no-decorate", "--max-count=20", branch_ref }
        local other_refs = {}
        for _, ref in ipairs(vim.split(vim.trim(refs_result.stdout or ""), "\n", { plain = true })) do
          if ref ~= "" and ref ~= branch_ref then other_refs[#other_refs + 1] = ref end
        end
        if #other_refs > 0 then
          args[#args + 1] = "--not"
          vim.list_extend(args, other_refs)
        end

        git_async(args, root, function(log_result)
          if log_result.code ~= 0 then
            callback(nil, result_error(log_result))
            return
          end
          local commits = {}
          for _, line in ipairs(vim.split(vim.trim(log_result.stdout or ""), "\n", { plain = true })) do
            if line ~= "" then commits[#commits + 1] = line end
          end
          callback(commits, nil)
        end)
      end
    )
  end)
  return true
end

local function archive_tag_name(branch, oid)
  return ("archive/deleted/%s/%s-%s"):format(branch, os.date("!%Y%m%dT%H%M%SZ"), oid:sub(1, 12))
end

---Archive an unattached local branch tip as a tag, then force-delete the branch.
---@param branch CoreGitBranch
---@param root string
---@param callback fun(ok: boolean, error?: string, archive_tag?: string)
---@return boolean started
function M.archive_and_force_delete_async(branch, root, callback)
  if not branch or not branch.branch then return reject(callback, "select a local branch first") end
  if branch.is_remote then return reject(callback, "remote-tracking branches cannot be deleted here") end
  if branch.current then return reject(callback, "cannot delete the current branch") end
  if branch.worktree then return reject(callback, "cannot delete a branch attached to a worktree") end

  local branch_ref = "refs/heads/" .. branch.branch
  git_async({ "rev-parse", "--verify", branch_ref .. "^{commit}" }, root, function(resolve)
    if resolve.code ~= 0 then
      callback(false, "branch no longer exists: " .. branch.branch)
      return
    end
    local oid = vim.trim(resolve.stdout or "")
    local archive_tag = archive_tag_name(branch.branch, oid)
    git_async({ "check-ref-format", "refs/tags/" .. archive_tag }, root, function(check)
      if check.code ~= 0 then
        callback(false, result_error(check))
        return
      end
      git_async({ "tag", archive_tag, oid }, root, function(tag_result)
        if tag_result.code ~= 0 then
          callback(false, result_error(tag_result))
          return
        end

        git_async({ "rev-parse", "--verify", branch_ref .. "^{commit}" }, root, function(recheck)
          local current_oid = recheck.code == 0 and vim.trim(recheck.stdout or "") or nil
          if current_oid ~= oid then
            callback(
              false,
              ("branch changed while deleting; nothing was deleted (archived earlier tip as %s)"):format(archive_tag),
              archive_tag
            )
            return
          end

          git_async({ "branch", "-D", "--", branch.branch }, root, function(deleted)
            if deleted.code ~= 0 then
              callback(false, result_error(deleted) .. " (recovery tag: " .. archive_tag .. ")", archive_tag)
              return
            end
            callback(true, nil, archive_tag)
          end)
        end)
      end)
    end)
  end)
  return true
end

---@class CoreGitBranchArchive
---@field text string
---@field tag string
---@field branch string
---@field timestamp string
---@field commit string
---@field subject string

local archive_prefix = "archive/deleted/"

---Parse recovery tags created by archived branch deletion.
---@param lines string[]
---@return CoreGitBranchArchive[]
function M.parse_archives(lines)
  local archives = {}
  for _, line in ipairs(lines) do
    local tag, commit, subject = line:match("^([^\t]+)\t([^\t]+)\t(.*)$")
    if tag and vim.startswith(tag, archive_prefix) then
      local branch, timestamp, archived_oid = tag:sub(#archive_prefix + 1):match("^(.+)/([^/]+)%-([%x]+)$")
      local valid_timestamp = timestamp and #timestamp == 16 and timestamp:match("^%d%d%d%d%d%d%d%dT%d%d%d%d%d%dZ$")
      if branch and valid_timestamp and archived_oid and #archived_oid == 12 then
        archives[#archives + 1] = {
          text = table.concat({ branch, timestamp, commit, subject }, " "),
          tag = tag,
          branch = branch,
          timestamp = timestamp,
          commit = commit,
          subject = subject,
        }
      end
    end
  end
  table.sort(archives, function(left, right)
    if left.timestamp == right.timestamp then return left.tag > right.tag end
    return left.timestamp > right.timestamp
  end)
  return archives
end

---List local archived-branch recovery tags without blocking Neovim.
---@param root string
---@param callback fun(archives: CoreGitBranchArchive[]|nil, error?: string)
---@return vim.SystemObj|nil
function M.list_archives_async(root, callback)
  return git_async(
    {
      "for-each-ref",
      "--format=%(refname:short)%09%(objectname)%09%(subject)",
      "refs/tags/" .. archive_prefix,
    },
    root,
    function(result)
      if result.code ~= 0 then
        callback(nil, result_error(result))
        return
      end
      callback(M.parse_archives(vim.split(vim.trim(result.stdout or ""), "\n", { plain = true })), nil)
    end
  )
end

---Restore a local branch from an archived-branch recovery tag.
---@param archive CoreGitBranchArchive
---@param name string
---@param root string
---@param callback fun(ok: boolean, error?: string, branch?: string)
---@return boolean started
function M.recover_archive_async(archive, name, root, callback)
  if not archive or not archive.tag then return reject(callback, "select a branch archive first") end
  if not vim.startswith(archive.tag, archive_prefix) then return reject(callback, "invalid branch archive tag") end

  with_valid_name(name, root, function(valid_name, name_error)
    if not valid_name then
      callback(false, name_error)
      return
    end
    git_async({ "show-ref", "--verify", "--quiet", "refs/tags/" .. archive.tag }, root, function(tag_ref)
      if tag_ref.code ~= 0 then
        callback(false, "branch archive no longer exists: " .. archive.tag)
        return
      end
      git_async({ "show-ref", "--verify", "--quiet", "refs/heads/" .. valid_name }, root, function(branch_ref)
        if branch_ref.code == 0 then
          callback(false, "local branch already exists: " .. valid_name)
          return
        end
        if branch_ref.code ~= 1 then
          callback(false, result_error(branch_ref))
          return
        end
        git_async({ "branch", "--no-track", valid_name, "refs/tags/" .. archive.tag }, root, function(created)
          if created.code ~= 0 then
            callback(false, result_error(created))
            return
          end
          callback(true, nil, valid_name)
        end)
      end)
    end)
  end)
  return true
end

return M
