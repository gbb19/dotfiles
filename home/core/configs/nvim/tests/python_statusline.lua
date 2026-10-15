local statusline = require("plugins.python.statusline")
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

check(statusline.status() == "", "non-Python startup should hide the Python indicator")
check(
  package.loaded["plugins.python.environment"] == nil,
  "statusline must not eagerly load Python environment tooling"
)
local environment = require("plugins.python.environment")
local state = require("plugins.python.state")
local security = require("core.workspace_security")
local original = {
  bufnr = vim.api.nvim_get_current_buf(),
  directory = vim.g.python_env_test_state_directory,
  current_root = security.current_root,
  is_trusted = security.is_trusted,
  notify = require("core.notify").notify,
  resolve = environment.resolve,
  path = vim.env.PATH,
}
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
temp = vim.uv.fs_realpath(temp)
local first = vim.fs.joinpath(temp, "primary")
local second = vim.fs.joinpath(temp, "worktree")
vim.fn.mkdir(first, "p")
vim.fn.mkdir(second, "p")
local venv = vim.fs.joinpath(first, ".venv")
local external = vim.fs.joinpath(temp, "external%env")
local inherited = assert(environment.resolve()).python
for _, directory in ipairs({ venv, external }) do
  local result = vim.system({ inherited, "-m", "venv", "--without-pip", directory }, { text = true }):wait()
  check(result.code == 0, "create virtual environment fixture: " .. tostring(result.stderr))
end
local active, trusted = first, true
vim.g.python_env_test_state_directory = vim.fs.joinpath(temp, "state")
security.current_root = function() return active end
security.is_trusted = function(root) return trusted and (root == first or root == second) end
local notifications = 0
require("core.notify").notify = function() notifications = notifications + 1 end
local bufnr = vim.api.nvim_create_buf(false, true)
vim.bo[bufnr].buftype = ""
vim.bo[bufnr].filetype = "python"
vim.b[bufnr].workspace_security_root = first

local ok, err = xpcall(function()
  vim.api.nvim_set_current_buf(bufnr)
  check(statusline.status() == "Python: PATH", "entering Python should display inherited environment")
  local configured = vim.iter(require("lualine").get_config().sections.lualine_x):any(
    function(component)
      return type(component) == "table" and component[1] == statusline.status and component.color == statusline.color
    end
  )
  check(configured, "lualine should include the Python environment component")
  check(environment.choose(first, venv), "select a local venv")
  check(statusline.status() == "Python: .venv", "selection event must update status immediately")
  environment.reset()
  check(statusline.status() == "Python: PATH", "reset event must immediately display inherited environment")
  environment.choose(first, external)
  check(statusline.status() == "Python: external%%env", "venv names must escape statusline percent codes")
  check(
    vim.api.nvim_eval_statusline(statusline.status(), {}).str == "Python: external%env",
    "escaped names must render literally"
  )

  local calls = 0
  environment.resolve = function(...)
    calls = calls + 1
    return original.resolve(...)
  end
  for _ = 1, 10 do
    statusline.status()
    statusline.color()
  end
  check(calls == 0, "statusline redraw must not resolve preferences or executables")
  environment.resolve = original.resolve

  active = second
  vim.b[bufnr].workspace_security_root = second
  vim.api.nvim_exec_autocmds("User", { pattern = "WorkspaceTabChanged", modeline = false })
  check(statusline.status() == "Python: PATH", "workspace switch must not reuse another root's selected venv")
  active = first
  vim.b[bufnr].workspace_security_root = first
  vim.api.nvim_exec_autocmds("TabEnter", { modeline = false })
  check(statusline.status() == "Python: external%%env", "returning to workspace must restore its effective environment")

  trusted = false
  check(statusline.status() == "", "Safe Mode must hide the environment badge")
  trusted = true
  vim.b[bufnr].workspace_security_quarantined = true
  check(statusline.status() == "", "quarantined Python buffers must not show a badge")
  vim.b[bufnr].workspace_security_quarantined = nil
  vim.bo[bufnr].buftype = "nofile"
  check(statusline.status() == "", "plugin Python buffers must not show a workspace environment")
  vim.bo[bufnr].buftype = ""
  vim.bo[bufnr].filetype = "lua"
  check(statusline.status() == "", "switching to another language must hide the badge")
  vim.bo[bufnr].filetype = "python"

  environment.choose(first, venv)
  vim.fn.delete(vim.fs.joinpath(venv, "pyvenv.cfg"))
  local count = notifications
  vim.api.nvim_exec_autocmds("FocusGained", { modeline = false })
  check(statusline.status() == "Python: PATH", "removed venv must show the effective inherited fallback")
  check(notifications == count, "status refresh must not produce notifications")
  environment.resolve(first)
  check(notifications == count + 1, "quiet status refresh must preserve the normal stale-venv warning")
  state.write(first, false)
  vim.env.PATH = ""
  statusline.refresh()
  check(
    statusline.status() == "Python: unavailable",
    "missing Python must not be labeled as a working inherited environment"
  )
  check(statusline.color() == "DiagnosticWarn", "missing interpreter should use the theme's warning highlight")
end, debug.traceback)

vim.env.PATH = original.path
vim.g.python_env_test_state_directory = original.directory
security.current_root = original.current_root
security.is_trusted = original.is_trusted
require("core.notify").notify = original.notify
environment.resolve = original.resolve
vim.api.nvim_set_current_buf(original.bufnr)
vim.api.nvim_buf_delete(bufnr, { force = true })
vim.fn.delete(temp, "rf")
if not ok then error(err) end
print(("Python statusline tests passed: %d assertions"):format(assertions))
