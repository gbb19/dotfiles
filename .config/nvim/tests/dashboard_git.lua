local dashboard_git = require("plugins.snacks.dashboard_git")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function run(command, cwd)
  local result = vim.system(command, { cwd = cwd, text = true }):wait()
  if result.code ~= 0 then error(vim.trim(result.stderr or result.stdout or "command failed"), 2) end
  return result
end

check(dashboard_git.parse_branch("main\n") == "main", "dashboard branch parser should trim Git output")
check(dashboard_git.parse_branch("\n") == nil, "dashboard should omit an empty or detached branch")

local original_cwd = vim.fn.getcwd()
local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")
temp_root = vim.uv.fs_realpath(temp_root)

local ok, err = xpcall(function()
  run({ "git", "init", "-q", "-b", "main" }, temp_root)
  run({ "git", "config", "user.email", "dashboard@example.invalid" }, temp_root)
  run({ "git", "config", "user.name", "Dashboard Test" }, temp_root)
  run({ "git", "config", "commit.gpgsign", "false" }, temp_root)
  vim.fn.writefile({ "dashboard" }, vim.fs.joinpath(temp_root, "README.md"))
  run({ "git", "add", "README.md" }, temp_root)
  run({ "git", "commit", "-q", "-m", "dashboard branch" }, temp_root)
  local long_branch = "feature/dashboard-displays-the-complete-current-branch-name"
  run({ "git", "switch", "-q", "-c", long_branch }, temp_root)
  vim.cmd.cd(vim.fn.fnameescape(temp_root))

  local section
  check(
    vim.wait(3000, function()
      section = dashboard_git.section()
      return section ~= nil
    end, 20),
    "dashboard should resolve the current Git branch asynchronously"
  )
  local text = table.concat(vim.tbl_map(function(chunk) return chunk[1] end, section.text))
  check(text:find(long_branch, 1, true) ~= nil, "dashboard should render the full current branch name")
  check(section.align == "center", "dashboard branch should be centered")

  run({ "git", "switch", "--detach", "-q" }, temp_root)
  local detached_done, detached_branch = false, "pending"
  dashboard_git.refresh(temp_root, function(branch)
    detached_branch, detached_done = branch, true
  end)
  check(not detached_done, "dashboard branch refresh must not block")
  check(vim.wait(3000, function() return detached_done end, 20), "detached branch refresh should complete")
  check(detached_branch == nil, "detached HEAD should not claim a branch name")
  check(dashboard_git.section() == nil, "dashboard should omit its Git line while detached")

  local workspace_security = require("core.workspace_security")
  local previous_mode = workspace_security.mode
  workspace_security.mode = "safe"
  local safe_done, safe_branch = false, "pending"
  local safe_process = dashboard_git.refresh(temp_root, function(branch)
    safe_branch, safe_done = branch, true
  end)
  check(safe_process == nil, "Safe Mode must not start a dashboard Git process")
  check(vim.wait(1000, function() return safe_done end, 20), "Safe Mode dashboard callback should complete")
  check(safe_branch == nil and dashboard_git.section() == nil, "Safe Mode should omit dashboard Git state")
  workspace_security.mode = previous_mode
end, debug.traceback)

vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Dashboard Git tests passed: %d assertions"):format(assertions))
