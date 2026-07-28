local workspace = require("plugins.overseer.workspace")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")
temp_root = vim.uv.fs_realpath(temp_root)

local ok, err = xpcall(function()
  local primary = vim.fs.joinpath(temp_root, "repo")
  local worktree = vim.fs.joinpath(primary, ".worktrees", "willow38")
  local child = vim.fs.joinpath(worktree, "packages", "app")
  local parent_tasks = vim.fs.joinpath(primary, ".vscode", "tasks.json")
  local local_tasks = vim.fs.joinpath(worktree, ".vscode", "tasks.json")
  vim.fn.mkdir(vim.fs.dirname(parent_tasks), "p")
  vim.fn.mkdir(child, "p")
  vim.fn.writefile({ '{"version":"2.0.0","tasks":[]}' }, parent_tasks)

  check(
    workspace.find_tasks_file(child, worktree) == nil,
    "a nested worktree must not inherit the primary checkout tasks"
  )
  check(
    workspace.get_tasks_file(child, primary, worktree) == nil,
    "the provider fallback must not search outside the workspace"
  )

  vim.fn.mkdir(vim.fs.dirname(local_tasks), "p")
  vim.fn.writefile({ '{"version":"2.0.0","tasks":[]}' }, local_tasks)
  check(
    workspace.find_tasks_file(child, worktree) == vim.uv.fs_realpath(local_tasks),
    "a worktree should discover its own tasks file"
  )
  check(
    workspace.find_tasks_file(primary, worktree) == nil,
    "searches starting outside the workspace must be rejected"
  )

  local safe_cwd, escaped = workspace.task_cwd("packages/app", worktree)
  check(safe_cwd == vim.uv.fs_realpath(child) and not escaped, "relative task cwd should use the worktree root")
  safe_cwd, escaped = workspace.task_cwd("../..", worktree)
  check(safe_cwd == vim.uv.fs_realpath(worktree) and escaped, "escaping task cwd should fall back to the worktree root")

  vim.fn.delete(vim.fs.dirname(local_tasks), "rf")
  local linked = vim.uv.fs_symlink(vim.fs.dirname(parent_tasks), vim.fs.dirname(local_tasks), {
    dir = true,
  })
  if linked then
    check(
      workspace.find_tasks_file(child, worktree) == nil,
      "a symlink must not make parent tasks appear inside the worktree"
    )
  end

  local captured_hook
  local fake_overseer = {
    add_template_hook = function(options, hook)
      check(options.module == "^vscode$", "the cwd guard should apply only to VS Code tasks")
      captured_hook = hook
    end,
  }
  local fake_vs_util = {}
  local fake_variables = {
    precalculate_vars = function()
      return { workspaceFolder = primary, fileWorkspaceFolder = primary }
    end,
    replace_vars = function(value, _, precalculated)
      return (value:gsub("%${([^}]+)}", precalculated))
    end,
  }
  workspace.install(fake_overseer, {
    root = worktree,
    vs_util = fake_vs_util,
    variables = fake_variables,
  })

  check(
    fake_vs_util.get_tasks_file(child, primary) == nil,
    "the installed provider guard should preserve the workspace boundary"
  )
  local variables = fake_variables.precalculate_vars()
  check(
    variables.workspaceFolder == vim.uv.fs_realpath(worktree)
      and variables.fileWorkspaceFolder == vim.uv.fs_realpath(worktree),
    "VS Code workspace variables should identify the current worktree"
  )
  check(
    fake_variables.replace_vars("${workspaceRoot}", {}, {}) == vim.uv.fs_realpath(worktree),
    "deprecated workspaceRoot variables must not resolve to the primary checkout"
  )
  local task = { cwd = "../primary" }
  captured_hook(task)
  check(task.cwd == vim.uv.fs_realpath(worktree), "the template hook should contain an escaping cwd")
end, debug.traceback)

vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Overseer workspace tests passed: %d assertions"):format(assertions))
