-- Optional real-tool smoke test. Run in a disposable workspace as documented in
-- docs/verification.md; the normal suite tests missing-tool behavior separately.
local root = assert(vim.env.NVIM_PYTHON_INTEGRATION_ROOT, "Set a disposable Python integration workspace")
assert(
  vim.uv.fs_realpath(root) == require("core.workspace_security").current_root(),
  "Launch Neovim in the test workspace"
)
for _, command in ipairs({ "python", "ruff", "basedpyright-langserver", "debugpy-adapter" }) do
  assert(vim.fn.executable(command) == 1, command .. " is required for the real-tool test")
end
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end
local function file(name, lines)
  local path = vim.fs.joinpath(root, name)
  vim.fn.writefile(lines, path)
  return path
end
file("pyproject.toml", { "[project]", 'name = "nvim-python-smoke"', 'version = "0.0.0"' })
local source = file("main.py", {
  "import pytest",
  "",
  "def greet(name: str) -> str:",
  "    return name",
  "",
  "result = greet(123)",
})
local test_file = file("test_example.py", { "def test_example():", "    assert 1 + 1 == 2" })
vim.cmd.edit(source)
local bufnr = vim.api.nvim_get_current_buf()
check(
  vim.wait(20000, function()
    local clients = vim.lsp.get_clients({ bufnr = bufnr })
    local names = {}
    for _, client in ipairs(clients) do
      if client.initialized then names[client.name] = true end
    end
    return names.basedpyright and names.ruff
  end, 50),
  "Basedpyright and Ruff should attach and initialize"
)
local environment = require("plugins.python.environment").resolve()
local client = vim.lsp.get_clients({ bufnr = bufnr, name = "basedpyright" })[1]
check(client.settings.python.pythonPath == environment.python, "real LSP should initialize with the chosen interpreter")
check(
  vim.wait(20000, function()
    for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
      if diagnostic.message:find("cannot be assigned", 1, true) then return true end
    end
  end, 50),
  "Basedpyright should publish a real type error"
)
local missing_import = false
for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
  if diagnostic.message:find('Import "pytest" could not be resolved', 1, true) then missing_import = true end
end
check(not missing_import, "Nix Python's pytest should resolve for the type checker")
local completion = client:request_sync("textDocument/completion", {
  textDocument = { uri = vim.uri_from_bufnr(bufnr) },
  position = { line = 5, character = 12 },
}, 15000, bufnr)
local found = false
for _, item in ipairs(completion and completion.result and (completion.result.items or completion.result) or {}) do
  if item.label == "greet" then found = true end
end
check(found, "real LSP should return function completion")
vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "value={ 'x':1,'y':2}" })
local formatted, format_error = require("conform").format({ bufnr = bufnr, async = false, lsp_format = "never" })
check(formatted and not format_error, "Ruff should format successfully")
check(
  vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] == 'value = {"x": 1, "y": 2}',
  "real Ruff should format the buffer"
)
vim.cmd.write()

require("plugins.overseer")
local templates = require("plugins.python.tasks").templates(root, test_file)
local task = require("overseer").new_task(templates[2].builder())
check(task:start(), "real pytest task should start")
check(vim.wait(20000, function() return task:is_complete() end, 50), "pytest task should finish")
check(task.status == "SUCCESS", "real pytest should pass through Overseer")
task:dispose(true)

local selector = require("plugins.python.environment")
local venv = vim.fs.joinpath(root, ".venv")
local created = vim.system({ environment.python, "-m", "venv", "--without-pip", venv }, { text = true }):wait()
check(created.code == 0, "create a real venv for debuggee selection")
check(selector.choose(root, venv), "select venv with live LSP attached")
check(client.settings.python.pythonPath == selector.venv_python(venv), "live LSP should receive an environment switch")
local debug_file = file("debug_me.py", {
  "import sys",
  ("assert sys.prefix == %s"):format(vim.json.encode(venv)),
  "x = 1",
  "y = x + 1",
  "print(y)",
})
vim.cmd.edit(debug_file)
require("plugins.dap")
local dap = require("dap")
vim.api.nvim_win_set_cursor(0, { 4, 0 })
dap.set_breakpoint()
local stopped, ended, exit_code = false, false, nil
dap.listeners.after.event_stopped.python_integration = function() stopped = true end
dap.listeners.after.event_terminated.python_integration = function() ended = true end
dap.listeners.after.event_exited.python_integration = function(_, body) exit_code = body.exitCode end
dap.run(vim.deepcopy(dap.configurations.python[1]))
check(
  vim.wait(30000, function() return stopped or ended end, 50) and stopped,
  "debugpy should stop at a real breakpoint"
)
check(
  vim.wait(10000, function()
    local session = dap.session()
    return session and session.stopped_thread_id ~= nil
  end, 50),
  "DAP should finish resolving the stopped thread"
)
dap.continue()
check(vim.wait(20000, function() return ended end, 50), "debug session should finish after continue")
check(exit_code == 0, "debuggee should exit successfully")
vim.wait(2000, function() return dap.session() == nil end, 50)
dap.clear_breakpoints()
selector.reset()
check(selector.resolve().venv == nil, "reset should restore inherited Python before pytest debug")
ended, exit_code = false, nil
vim.cmd.edit(test_file)
dap.run(vim.deepcopy(dap.configurations.python[2]))
check(vim.wait(30000, function() return ended end, 50), "debugpy should run pytest as a module")
check(exit_code == 0, "pytest under debugpy should pass")
for _, event in ipairs({ "event_stopped", "event_terminated", "event_exited" }) do
  dap.listeners.after[event].python_integration = nil
end
vim.wait(2000, function() return dap.session() == nil end, 50)
for _, lsp in ipairs(vim.lsp.get_clients()) do
  lsp:stop(true)
end
print(("Python real-tool integration passed: %d assertions"):format(assertions))
