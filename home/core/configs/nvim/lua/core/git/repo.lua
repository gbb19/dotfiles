local M = {}

local function result_error(result)
  local detail = vim.trim(result.stderr or "")
  if detail == "" then detail = vim.trim(result.stdout or "") end
  return detail ~= "" and detail or ("git exited with status %d"):format(result.code)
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

---Parse `git status --porcelain=v1 -z` into statuses keyed by relative path.
---Rename/copy records use the destination path, which is the first path in
---the NUL-delimited form.
---@param output string
---@return table<string, string>
function M.parse_status(output)
  local statuses = {}
  local records = vim.split(output or "", "\0", { plain = true, trimempty = true })
  local index = 1
  while index <= #records do
    local status, path = records[index]:match("^(..) (.*)$")
    if status and path and path ~= "" then
      statuses[path] = status
      if status:find("[RC]") then index = index + 1 end
    end
    index = index + 1
  end
  return statuses
end

---Return the current repository root, or nil outside a Git repository.
---@return string|nil
function M.root()
  local root = vim.trim(vim.fn.system({ "git", "rev-parse", "--show-toplevel" }))
  return (vim.v.shell_error == 0 and root ~= "") and root or nil
end

---Return the current branch name, or nil when Git cannot resolve HEAD.
---@return string|nil
function M.current_branch()
  local branch = vim.trim(vim.fn.system({ "git", "rev-parse", "--abbrev-ref", "HEAD" }))
  return (vim.v.shell_error == 0 and branch ~= "") and branch or nil
end

---Resolve repository root and branch without blocking Neovim's UI.
---@param cwd? string
---@param callback fun(context: { root: string, branch: string }|nil, error?: string)
---@return fun() cancel
function M.context_async(cwd, callback)
  cwd = cwd or vim.fn.getcwd()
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

  local function run(args, on_result)
    local process
    process = git_async(args, cwd, function(result)
      if cancelled or finished or (active_process and active_process ~= process) then return end
      active_process = nil
      on_result(result)
    end)
    active_process = process
  end

  run({ "rev-parse", "--show-toplevel", "--abbrev-ref", "HEAD" }, function(result)
    if result.code ~= 0 then
      finish(nil, result_error(result))
      return
    end
    local lines = vim.split(result.stdout or "", "\n", { plain = true, trimempty = true })
    local root = vim.trim(lines[1] or "")
    local branch = vim.trim(lines[2] or "")
    if root == "" then
      finish(nil, "Git returned an empty repository root")
      return
    end
    if branch == "" then
      finish(nil, "Git returned an empty branch name")
      return
    end
    finish({ root = root, branch = branch }, nil)
  end)

  return cancel
end

---Read the working-tree status without blocking Neovim's UI.
---@param cwd string
---@param callback fun(statuses: table<string, string>|nil, error?: string)
---@return fun() cancel
function M.status_async(cwd, callback)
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

  local function finish(statuses, error)
    if cancelled or finished then return end
    finished = true
    active_process = nil
    callback(statuses, error)
  end

  local process
  process = git_async(
    { "--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=all" },
    cwd,
    function(result)
      if cancelled or finished or (active_process and active_process ~= process) then return end
      if result.code ~= 0 then
        finish(nil, result_error(result))
        return
      end
      finish(M.parse_status(result.stdout or ""), nil)
    end
  )
  active_process = process

  return cancel
end

return M
