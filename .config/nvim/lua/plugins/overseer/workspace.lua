local M = {}

local function canonical(path)
  if type(path) ~= "string" or path == "" then return nil end

  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  local resolved = vim.uv.fs_realpath(absolute)
  if resolved then return vim.fs.normalize(resolved) end

  -- Resolve the closest existing ancestor so a missing final directory cannot
  -- hide a symlink that escapes the workspace.
  local suffix = {}
  local cursor = absolute
  while cursor and cursor ~= "" and not vim.uv.fs_stat(cursor) do
    table.insert(suffix, 1, vim.fs.basename(cursor))
    local parent = vim.fs.dirname(cursor)
    if parent == cursor then break end
    cursor = parent
  end
  resolved = cursor and vim.uv.fs_realpath(cursor) or cursor
  if not resolved then return absolute end
  for _, part in ipairs(suffix) do
    resolved = vim.fs.joinpath(resolved, part)
  end
  return vim.fs.normalize(resolved)
end

local function is_within(path, root)
  local relative = vim.fs.relpath(root, path)
  return relative ~= nil
    and relative ~= ".."
    and not relative:match("^%.%.[/\\]")
end

---@param start? string
---@param root string
---@return string?
function M.find_tasks_file(start, root)
  root = canonical(root)
  local directory = canonical(start)
  if not root or not directory then return nil end

  local stat = vim.uv.fs_stat(directory)
  if stat and stat.type ~= "directory" then directory = vim.fs.dirname(directory) end
  if not is_within(directory, root) then return nil end

  while directory and is_within(directory, root) do
    local candidate = vim.fs.joinpath(directory, ".vscode", "tasks.json")
    local candidate_stat = vim.uv.fs_stat(candidate)
    if candidate_stat and candidate_stat.type == "file" then
      local resolved = canonical(candidate)
      if resolved and is_within(resolved, root) then return resolved end
    end
    if directory == root then break end
    local parent = vim.fs.dirname(directory)
    if parent == directory then break end
    directory = parent
  end
end

---@param cwd? string
---@param dir? string
---@param root string
---@return string?
function M.get_tasks_file(cwd, dir, root)
  return M.find_tasks_file(cwd, root) or M.find_tasks_file(dir, root)
end

---@param cwd? string
---@param root string
---@return string, boolean
function M.task_cwd(cwd, root)
  root = assert(canonical(root), "workspace root is required")
  if type(cwd) ~= "string" or cwd == "" then return root, false end

  local candidate = vim.fn.isabsolutepath(cwd) == 1 and cwd or vim.fs.joinpath(root, cwd)
  candidate = canonical(candidate)
  if candidate and is_within(candidate, root) then return candidate, false end
  return root, true
end

---@class OverseerWorkspaceInstallOptions
---@field root? string
---@field vs_util? table
---@field variables? table

---@param overseer table
---@param opts? OverseerWorkspaceInstallOptions
function M.install(overseer, opts)
  opts = opts or {}
  local security = require("core.workspace_security")
  local function root()
    return assert(canonical(opts.root or security.current_root() or security.root or vim.fn.getcwd()))
  end
  local vs_util = opts.vs_util or require("overseer.vscode.vs_util")
  local variables = opts.variables or require("overseer.vscode.variables")
  if vs_util._dotfiles_workspace_root then return end
  vs_util._dotfiles_workspace_root = true

  vs_util.get_tasks_file = function(cwd, dir)
    return M.get_tasks_file(cwd, dir, root())
  end

  local original_precalculate = variables.precalculate_vars
  variables.precalculate_vars = function()
    local values = original_precalculate()
    local active_root = root()
    values.workspaceFolder = active_root
    values.workspaceRoot = active_root
    values.workspaceFolderBasename = vim.fs.basename(active_root)
    values.fileWorkspaceFolder = active_root
    values.cwd = active_root
    return values
  end

  local original_replace = variables.replace_vars
  variables.replace_vars = function(value, params, precalculated)
    local active_root = root()
    precalculated = vim.tbl_extend("force", precalculated or {}, {
      workspaceFolder = active_root,
      workspaceRoot = active_root,
      workspaceFolderBasename = vim.fs.basename(active_root),
      fileWorkspaceFolder = active_root,
      cwd = active_root,
    })
    return original_replace(value, params, precalculated)
  end

  overseer.add_template_hook({ module = "^vscode$" }, function(task_defn)
    local active_root = root()
    local escaped
    task_defn.cwd, escaped = M.task_cwd(task_defn.cwd, active_root)
    if escaped then
      vim.notify_once(
        ("Overseer task cwd escaped the workspace; using %s instead"):format(
          vim.fn.fnamemodify(active_root, ":~")
        ),
        vim.log.levels.WARN,
        { title = "Workspace Tasks" }
      )
    end
  end)
end

return M
