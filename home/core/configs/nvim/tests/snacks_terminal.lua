local terminal = require("plugins.snacks.terminal")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local normal_map = vim.fn.maparg("<leader>tt", "n", false, true)
local terminal_map = vim.fn.maparg("<leader>tt", "t", false, true)
check(normal_map.desc == "Toggle Workspace Terminal", "normal mode should expose the workspace terminal mapping")
check(terminal_map.desc == "Toggle Workspace Terminal", "terminal mode should expose the same toggle mapping")
check(vim.fn.exists(":WorkspaceTerminal") == 2, "workspace terminal command should be registered")
check(
  vim.deep_equal(
    terminal.resolve_shell(function() return "/usr/local/bin/zsh" end, "/bin/sh"),
    { "/usr/local/bin/zsh" }
  ),
  "workspace terminal should prefer zsh from PATH"
)
check(
  terminal.resolve_shell(function() return "" end, "/bin/sh") == "/bin/sh",
  "workspace terminal should fall back to Neovim's configured shell"
)
check(
  terminal.resolve_shell(function() return "C:\\Program Files\\Git\\bin\\zsh.exe" end, "pwsh.exe", true) == "pwsh.exe",
  "native Windows should preserve its configured shell even when Git exposes zsh"
)

local terminal_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_set_current_buf(terminal_buf)
local terminal_job = vim.fn.jobstart({ vim.o.shell, "-c", "sleep 10" }, { term = true })
check(terminal_job > 0, "terminal lifecycle test should start a job")
terminal.stop_jobs()
local stopped = vim.fn.jobwait({ terminal_job }, 1000)[1]
check(stopped ~= -1, "terminal jobs should stop before Neovim exits")
if vim.api.nvim_buf_is_valid(terminal_buf) then vim.api.nvim_buf_delete(terminal_buf, { force = true }) end

local original_terminal = Snacks.terminal
local original_cwd = vim.fn.getcwd()
local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")
temp_root = vim.uv.fs_realpath(temp_root)

local call = nil
local ok, err = xpcall(function()
  Snacks.terminal = function(command, opts) call = { command = command, opts = opts } end
  vim.cmd.cd(vim.fn.fnameescape(temp_root))
  terminal.toggle()

  check(call ~= nil, "workspace terminal should delegate to Snacks terminal")
  check(call.command == nil, "workspace terminal should open the configured interactive shell")
  check(call.opts.cwd == temp_root, "terminal cwd should follow Neovim's current workspace")
  check(vim.deep_equal(call.opts.shell, terminal.resolve_shell()), "terminal should receive the resolved shell")
  check(call.opts.win.position == "float", "workspace terminal should open in a float")
  check(
    call.opts.win.width == 0.9 and call.opts.win.height == 0.85,
    "terminal float should leave editor context visible"
  )
  check(call.opts.win.border == "rounded", "terminal float should use the configured border")
end, debug.traceback)

Snacks.terminal = original_terminal
vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

local original_focus = Snacks.terminal.focus
local nested_call = nil
ok, err = xpcall(function()
  Snacks.terminal.focus = function(command, opts)
    nested_call = { command = command, opts = opts }
    return { nested = true }
  end

  local nested = terminal.open_nvim("/tmp/another project/file.lua", "/tmp/another project")
  check(nested and nested.nested == true, "nested Neovim should return the Snacks terminal instance")
  check(type(nested_call.command) == "table", "nested Neovim should use an argv command")
  check(nested_call.command[1] == vim.v.progpath, "nested Neovim should reuse the current executable")
  check(
    nested_call.command[2] == "/tmp/another project/file.lua",
    "nested Neovim should pass the exact path without shell interpolation"
  )
  check(nested_call.opts.cwd == "/tmp/another project", "nested Neovim should start in the target workspace")
  check(nested_call.opts.env.NVIM_WORKSPACE_ISOLATED_FILE == nested_call.command[2], "mark the isolated launch file")
  check(nested_call.opts.interactive == true, "nested Neovim should remain interactive")
  check(nested_call.opts.auto_close == true, "the terminal should close after nested Neovim exits")
  check(nested_call.opts.win.position == "float", "nested Neovim should open in a float")
  check(
    nested_call.opts.win.width == 0.96 and nested_call.opts.win.height == 0.9,
    "nested Neovim should use most of the editor while retaining the outer context"
  )
  check(nested_call.opts.win.border == "rounded", "nested Neovim should use a visible boundary")
  check(
    nested_call.opts.win.title:find("another project", 1, true) ~= nil,
    "nested Neovim should identify its workspace in the title"
  )
end, debug.traceback)

Snacks.terminal.focus = original_focus
if not ok then error(err) end

print(("Snacks workspace terminal test passed: %d assertions"):format(assertions))
