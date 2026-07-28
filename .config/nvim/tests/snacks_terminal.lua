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

local original_terminal = Snacks.terminal
local original_cwd = vim.fn.getcwd()
local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")
temp_root = vim.uv.fs_realpath(temp_root)

local call = nil
local ok, err = xpcall(function()
  Snacks.terminal = function(command, opts)
    call = { command = command, opts = opts }
  end
  vim.cmd.cd(vim.fn.fnameescape(temp_root))
  terminal.toggle()

  check(call ~= nil, "workspace terminal should delegate to Snacks terminal")
  check(call.command == nil, "workspace terminal should open the configured interactive shell")
  check(call.opts.cwd == temp_root, "terminal cwd should follow Neovim's current workspace")
  check(vim.deep_equal(call.opts.shell, terminal.resolve_shell()), "terminal should receive the resolved shell")
  check(call.opts.win.position == "float", "workspace terminal should open in a float")
  check(call.opts.win.width == 0.9 and call.opts.win.height == 0.85, "terminal float should leave editor context visible")
  check(call.opts.win.border == "rounded", "terminal float should use the configured border")
end, debug.traceback)

Snacks.terminal = original_terminal
vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Snacks workspace terminal test passed: %d assertions"):format(assertions))
