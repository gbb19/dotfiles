require("plugins.auto-session")

local auto_session = require("auto-session")
local config = require("auto-session.config")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

check(
  not vim.tbl_contains(vim.split(vim.o.sessionoptions, ","), "terminal"),
  "terminal processes must not be serialized into editor sessions"
)
check(config.continue_restore_on_error, "old sessions should continue restoring after a stale terminal")
check(type(config.restore_error_handler) == "function", "session restore should install a recovery handler")

local notification
local original_notify_once = vim.notify_once
vim.notify_once = function(message, level, opts)
  notification = { message = message, level = level, opts = opts }
end
local handled = config.restore_error_handler(
  'Vim(setlocal):E474: Invalid argument: buftype=terminal'
)
vim.notify_once = original_notify_once

check(handled == true, "a stale terminal restore error should not disable autosave")
check(
  notification
    and notification.level == vim.log.levels.WARN
    and notification.opts.title == "Auto Session",
  "recovering a stale terminal should show one actionable warning"
)

local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")
local session_path = vim.fs.joinpath(temp_root, "terminal.vim")
local terminal_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_win_set_buf(0, terminal_buf)
vim.api.nvim_buf_set_name(terminal_buf, "term://" .. temp_root .. "//123:zsh")
vim.api.nvim_open_term(terminal_buf, {})
vim.bo[terminal_buf].filetype = "snacks_terminal"
vim.cmd("mksession! " .. vim.fn.fnameescape(session_path))

local session_source = table.concat(vim.fn.readfile(session_path), "\n")
check(
  not session_source:find("setlocal buftype=terminal", 1, true),
  "new sessions must not persist terminal buffer options"
)
check(
  not session_source:find("snacks_terminal", 1, true),
  "new sessions must not persist Snacks terminal windows"
)

local stale_session = vim.fs.joinpath(temp_root, "stale-terminal.vim")
vim.fn.writefile({
  "let SessionLoad = 1",
  "enew",
  "setlocal buftype=terminal",
  "let g:auto_session_recovered_after_terminal = 1",
  "unlet SessionLoad",
}, stale_session)
local original_control_dir = config.session_lens.session_control.control_dir
config.session_lens.session_control.control_dir = vim.fs.joinpath(temp_root, "control") .. "/"
local restored = auto_session.restore_session_file(stale_session, { show_message = false })
config.session_lens.session_control.control_dir = original_control_dir

check(restored, "a session containing the old terminal error should still restore")
check(
  vim.g.auto_session_recovered_after_terminal == 1,
  "restore should continue past a stale terminal and recover the remaining session"
)
check(config.auto_save, "recovering an old terminal session must keep autosave enabled")

auto_session.disable_auto_save()
vim.fn.delete(temp_root, "rf")

print(("Auto-session safety passed: %d assertions"):format(assertions))
