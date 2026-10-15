require("plugins.overseer")
require("plugins.lsp")
local overseer = require("overseer")
local environment = require("plugins.python.environment")
local state = require("plugins.python.state")
local tasks = require("plugins.python.tasks")
local python_dap = require("plugins.dap.python")
local security = require("core.workspace_security")
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
temp = vim.uv.fs_realpath(temp)
local first = vim.fs.joinpath(temp, "primary workspace")
local second = vim.fs.joinpath(temp, "worktree")
local external = vim.fs.joinpath(temp, "external venv")
vim.fn.mkdir(first, "p")
vim.fn.mkdir(second, "p")
local venv = vim.fs.joinpath(first, ".venv")
local inherited = assert(environment.resolve()).python
for _, directory in ipairs({ venv, external }) do
  local result = vim.system({ inherited, "-m", "venv", "--without-pip", directory }, { text = true }):wait()
  check(result.code == 0, "create real venv: " .. tostring(result.stderr))
end
local source = vim.fs.joinpath(first, "example with spaces.py")
vim.fn.writefile({ "print('python-task-ok')" }, source)

local original = {
  directory = vim.g.python_env_test_state_directory,
  current_root = security.current_root,
  is_trusted = security.is_trusted,
  require_trusted = security.require_trusted,
  workspace_for_path = security.workspace_for_path,
  get_clients = vim.lsp.get_clients,
  select = vim.ui.select,
  input = vim.ui.input,
  notify = require("core.notify").notify,
  path = vim.env.PATH,
  virtual_env = vim.env.VIRTUAL_ENV,
}
vim.g.python_env_test_state_directory = vim.fs.joinpath(temp, "state")
local active = first
local trusted = true
security.current_root = function() return active end
security.is_trusted = function(root) return trusted and (root == first or root == second) end
security.require_trusted = function() return security.is_trusted(active) end
security.workspace_for_path = function(path) return vim.startswith(path, second) and second or first end
local notices = {}
require("core.notify").notify = function(key, detail) notices[#notices + 1] = { key, detail } end
local changed = {}
local first_client = {
  root_dir = first,
  settings = {},
  config = {},
  notify = function(_, method, params) changed[#changed + 1] = { method, params } end,
}
local second_changes = 0
local second_client =
  { root_dir = second, settings = {}, config = {}, notify = function() second_changes = second_changes + 1 end }
vim.lsp.get_clients = function() return { first_client, second_client } end

local ok, err = xpcall(function()
  check(vim.fn.exists(":PythonEnvSelect") == 2, "environment commands must be registered at startup")
  check(vim.fn.maparg("<leader>cv", "n") ~= "", "environment picker should have a keymap")
  local baseline = environment.resolve(first)
  check(baseline.python == inherited and baseline.venv == nil, "existing .venv must not override inherited default")
  local candidates = environment.candidates(first)
  check(#candidates == 3 and candidates[1].current, "picker should show default, local venv, and manual choice")
  check(candidates[2].directory == venv, "picker should discover root .venv")

  check(environment.choose(first, venv), "select real virtual environment")
  local selected = environment.resolve(first)
  local selected_python = assert(environment.venv_python(venv))
  check(selected.python == selected_python and selected.venv == venv, "selection should preserve the venv Python path")
  local python_check = vim.system({ selected.python, "-c", "import sys; print(sys.prefix)" }, { text = true }):wait()
  check(vim.trim(python_check.stdout) == venv, "interpreter should see the selected venv as sys.prefix")
  check(
    first_client.settings.python.pythonPath == selected.python and #changed == 1,
    "switch should refresh only this workspace's Basedpyright"
  )
  check(second_changes == 0, "switching primary must not update another workspace's LSP")
  check(changed[1][1] == "workspace/didChangeConfiguration", "switch should use the LSP settings notification")
  check(environment.resolve(second).python == inherited, "another worktree must keep inherited Python")

  package.loaded["plugins.python.state"] = nil
  check(require("plugins.python.state").read(first) == venv, "choice should survive a module/process reload")
  local record = vim.fs.joinpath(vim.g.python_env_test_state_directory, vim.fn.sha256(first) .. ".json")
  if vim.fn.has("win32") == 0 then
    check(vim.uv.fs_stat(record).mode % 512 == 384, "persisted preference should be private")
  end
  check(environment.choose(second, external), "worktree may explicitly select an external venv")
  check(
    environment.resolve(first).venv == venv and environment.resolve(second).venv == external,
    "persisted choices must remain independent"
  )

  local before = { root_dir = first, settings = { basedpyright = { analysis = {} } } }
  local client_settings = before.settings
  environment.before_init({}, before)
  check(
    client_settings == before.settings and client_settings.python ~= nil,
    "before_init must update the settings table already captured by native LSP"
  )
  check(
    before.settings.python.pythonPath == selected.python,
    "new LSP clients should receive persisted Python before initialize"
  )
  check(before.settings.basedpyright ~= nil, "LSP override should retain existing server settings")
  local child = environment.child_env(selected)
  check(
    child.VIRTUAL_ENV == venv and vim.startswith(child.PATH, vim.fs.dirname(selected.python)),
    "child process should receive selected venv"
  )
  check(
    vim.env.PATH == original.path and vim.env.VIRTUAL_ENV == original.virtual_env,
    "selecting must not mutate global environment"
  )

  local items, select_callback, input_callback
  vim.ui.select = function(values, _, cb)
    items, select_callback = values, cb
  end
  vim.ui.input = function(_, cb) input_callback = cb end
  environment.select()
  check(items[2].current == true, "picker should mark the selected venv")
  select_callback(nil)
  check(state.read(first) == venv, "canceling picker must preserve selection")
  select_callback(items[#items])
  input_callback("")
  check(state.read(first) == venv, "canceling directory input must preserve selection")
  input_callback("../external venv")
  check(state.read(first) == external, "manual relative directory should resolve against captured workspace")
  environment.select()
  active = second
  select_callback(items[1])
  check(
    state.read(first) == false and state.read(second) == external,
    "picker callback must retain source workspace after tab switch"
  )
  active = first
  check(not environment.choose(first, first), "directory without pyvenv.cfg must be rejected")

  environment.choose(first, venv)
  local templates = tasks.templates(first, source)
  check(#templates == 3, "Python should offer run, pytest, and pytest-current-file")
  local snapshot = templates[1].builder()
  check(
    snapshot.cmd == selected_python and snapshot.args[1] == source and snapshot.cwd == first,
    "task should preserve argv with spaces and workspace cwd"
  )
  check(snapshot.env.VIRTUAL_ENV == venv, "Python tasks should receive child environment overrides")
  environment.choose(first, external)
  local latest = templates[1].builder()
  check(latest.cmd == environment.venv_python(external), "task creation should resolve the latest selection")
  check(snapshot.cmd == selected_python, "existing task definition must retain its interpreter")
  check(templates[3].builder().args[4] == source, "pytest-file should use argv rather than a shell string")

  local definition = templates[1].builder()
  local task = overseer.new_task(definition)
  check(task:start(), "real Python task should start")
  check(vim.wait(5000, function() return task:is_complete() end), "Python task should finish")
  check(task.status == "SUCCESS", "actual interpreter should execute a path containing spaces")
  task:dispose(true)

  local guard = require("overseer.component.python_guard").constructor({ root = first, python = selected_python })
  trusted = false
  check(guard:on_pre_start() == false, "task start should recheck workspace trust")
  check(
    environment.resolve(first) == nil and #environment.candidates(first) == 0,
    "Safe Mode must not load persisted environment"
  )
  check(not environment.choose(first, venv), "Safe Mode must block selection writes")
  trusted = true
  local missing = require("overseer.component.python_guard").constructor({ root = first, python = "/missing/python" })
  check(missing:on_pre_start() == false, "task start should reject a missing captured interpreter")

  local dap = { adapters = {}, configurations = {} }
  python_dap.setup(dap)
  check(#dap.configurations.python == 2, "DAP should offer file and pytest configurations")
  check(dap.configurations.python[2].module == "pytest", "pytest debug should launch as a module")
  local prepared = python_dap.prepare({ cwd = first, program = source })
  check(
    prepared.pythonPath == environment.venv_python(external),
    "debug should use the same selected interpreter as tasks"
  )
  check(prepared.env.VIRTUAL_ENV == external, "debuggee should receive selected child environment")
  local explicit = python_dap.prepare({ cwd = first, pythonPath = inherited })
  check(explicit.pythonPath == inherited, "project launch configuration may specify its own Python")
  check(explicit.env == nil, "explicit project Python must not inherit the selector's venv override")
  local subdirectory = vim.fs.joinpath(first, "src")
  local nested = python_dap.prepare({ cwd = subdirectory })
  check(
    nested.cwd == subdirectory and nested.pythonPath == prepared.pythonPath,
    "project launch cwd may be a subdirectory without changing workspace selection"
  )
  local resolve_adapter = python_dap.resolve_adapter_command
  python_dap.resolve_adapter_command = function() return nil end
  local adapter_called = false
  dap.adapters.python(function() adapter_called = true end, {})
  check(
    not adapter_called and notices[#notices][1] == "python_tool_missing",
    "missing debugger should notify and abort cleanly"
  )
  python_dap.resolve_adapter_command = function() return "/fake/debugpy-adapter" end
  local adapter
  dap.adapters.python(function(value) adapter = value end, {})
  check(adapter.command == "/fake/debugpy-adapter", "adapter should use PATH tool independently of selected Python")
  adapter.enrich_config({ cwd = first }, function(value) prepared = value end)
  check(
    prepared.pythonPath == environment.venv_python(external),
    "adapter should enrich the actual launch configuration"
  )
  python_dap.resolve_adapter_command = resolve_adapter

  check(environment.choose(first, venv), "restore local venv before stale-state test")
  vim.fn.delete(vim.fs.joinpath(venv, "pyvenv.cfg"))
  local restored = environment.resolve(first)
  check(
    restored.venv == nil and restored.python == inherited,
    "removed/invalid venv should fall back to inherited environment"
  )
  check(notices[#notices][1] == "python_env_unavailable", "stale selection should notify")
  local count = #notices
  environment.resolve(first)
  check(#notices == count, "stale preference warning should not repeat for every resolve")
  environment.reset()
  check(state.read(first) == false and environment.resolve(first).venv == nil, "reset must persist inherited selection")
  vim.fn.writefile({ "{broken" }, record)
  check(environment.resolve(first).python == inherited, "malformed state must fall back safely")
  vim.fn.writefile({ vim.json.encode({ version = 1, root = second, venv = external }) }, record)
  check(state.read(first) == nil, "state must not accept another root's record")
  vim.env.PATH = ""
  check(environment.resolve(first) == nil, "missing Python should return a useful failure")
  check(#tasks.templates(first, source) == 0, "no Python should produce no runnable templates")
  vim.env.PATH = original.path

  local path = require("plugins.lsp.path")
  local mason = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin")
  local sep = package.config:sub(1, 1) == "\\" and ";" or ":"
  local combined = path.with_mason_bin("/devshell/bin")
  check(combined == "/devshell/bin" .. sep .. mason, "Mason must follow inherited tools")
  check(path.with_mason_bin(combined) == combined, "appending Mason should be idempotent")
  check(
    path.with_mason_bin(mason .. sep .. "/devshell/bin") == combined,
    "an existing prepended Mason path must move to fallback"
  )
  check(require("mason.settings").current.PATH == "skip", "Mason setup must not prepend itself again")
end, debug.traceback)

vim.env.PATH = original.path
vim.env.VIRTUAL_ENV = original.virtual_env
vim.g.python_env_test_state_directory = original.directory
security.current_root = original.current_root
security.is_trusted = original.is_trusted
security.require_trusted = original.require_trusted
security.workspace_for_path = original.workspace_for_path
vim.lsp.get_clients = original.get_clients
vim.ui.select = original.select
vim.ui.input = original.input
require("core.notify").notify = original.notify
for _, task in ipairs(overseer.list_tasks()) do
  task:dispose(true)
end
vim.fn.delete(temp, "rf")
if not ok then error(err) end
print(("Python workflow tests passed: %d assertions"):format(assertions))
