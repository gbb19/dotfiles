-- Run without plugins and with private state: trust actions must never update
-- the developer's real trust database or restart the test runner.
if not vim.env.NVIM_RESTART_TEST_ROOT then
  local config = vim.fn.getcwd()
  local temporary = vim.fn.tempname()
  vim.fn.mkdir(temporary .. "/project", "p")
  local result = vim.system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-n",
    "-i",
    "NONE",
    "+lua local ok,err=pcall(dofile,"
      .. string.format("%q", config .. "/tests/workspace_restart.lua")
      .. "); if not ok then io.stderr:write(tostring(err)); vim.cmd('cquit 1') end",
    "+qa",
  }, {
    cwd = temporary .. "/project",
    env = {
      NVIM_RESTART_TEST_ROOT = temporary,
      NVIM_RESTART_TEST_CONFIG = config,
      XDG_CONFIG_HOME = temporary .. "/config",
      XDG_STATE_HOME = temporary .. "/state",
      XDG_DATA_HOME = temporary .. "/data",
      NVIM_LOG_FILE = temporary .. "/nvim.log",
      NVIM_WORKSPACE_TRUST_TOKEN = "",
      NVIM_WORKSPACE_FORCE_SAFE = "",
      NVIM_WORKSPACE_RESTART_CWD = "",
    },
    text = true,
  }):wait()
  vim.fn.delete(temporary, "rf")
  assert(result.code == 0, result.stderr .. result.stdout)
  print(vim.trim(result.stdout .. result.stderr))
  return
end

local config = vim.env.NVIM_RESTART_TEST_CONFIG
vim.opt.runtimepath:prepend(config)
package.path = config .. "/lua/?.lua;" .. config .. "/lua/?/init.lua;" .. package.path
local security = require("core.workspace_security")
local session = require("core.workspace_security.session")
local worktrees = require("core.git.worktrees")
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  assert(condition, message)
end

local notifications = {}
vim.notify = function(message) notifications[#notifications + 1] = message end

security.initialize()
local root = security.root
check(not security.is_trusted(), "temporary workspace must start untrusted")
local original_cmd = vim.cmd
local captured, fail_restart
local function capture_restart(command)
  if type(command) ~= "string" or not command:match("^restart") then return original_cmd(command) end
  local parsed = vim.api.nvim_parse_cmd(command, {})
  check(parsed.cmd == "restart" and not parsed.bang, "restart must parse without bang")
  check(command == "restart" or command:match("^restart lua "), "restart must use native :qall, without +qall!")
  captured = {
    command = command,
    args = parsed.args,
    cwd = vim.fn.getcwd(),
    marker = vim.env.NVIM_WORKSPACE_RESTART_CWD,
    token = vim.env.NVIM_WORKSPACE_TRUST_TOKEN,
    restore = vim.env.NVIM_WORKTREE_SESSION_RESTORE,
  }
  if fail_restart == "modified" then
    -- Exercise the native quit refusal used by :restart without exiting.
    original_cmd("qall")
    error("native :qall unexpectedly accepted modified buffers")
  elseif fail_restart then
    error("simulated restart failure")
  end
end
vim.cmd = capture_restart

local function probe(extra_env)
  local result = vim.system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-n",
    "-i",
    "NONE",
    "+lua package.path="
      .. string.format("%q", package.path)
      .. ";"
      .. "local s=require('core.workspace_security'); s.initialize();"
      .. "io.write(s.mode .. '|' .. s.reason .. '|' .. s.root .. '|'"
      .. " .. tostring(vim.env.NVIM_WORKSPACE_RESTART_CWD) .. '|'"
      .. " .. tostring(vim.env.NVIM_WORKSPACE_TRUST_TOKEN))",
    "+qa",
  }, { cwd = root, env = extra_env, text = true }):wait()
  check(result.code == 0, "fresh process probe failed: " .. result.stderr)
  return vim.trim(result.stdout)
end

check(security.trust_once(), "Trust once should start native restart")
local token = captured.token
check(type(token) == "string" and #token == 64, "Trust once must hand off a nonce")
check(captured.cwd == root and captured.marker == root, "restart must forward canonical cwd")
check(probe() == "trusted|session|" .. root .. "|nil|nil", "new process must consume trust and cwd markers")
check(probe() == "safe|unknown|" .. root .. "|nil|nil", "replaying the same nonce must not grant trust")
session.revoke(token)
vim.env.NVIM_WORKSPACE_RESTART_CWD = nil

-- A refused quit must preserve buffer contents, revoke the handoff, and allow
-- saving followed by another trust attempt.
local file = root .. "/unsaved.txt"
original_cmd("edit " .. vim.fn.fnameescape(file))
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "keep these edits" })
fail_restart = "modified"
check(not security.trust_once(), "unsaved buffer must refuse restart")
check(notifications[#notifications]:find("E37", 1, true), "native quit must report unsaved changes")
check(vim.bo.modified and vim.api.nvim_get_current_line() == "keep these edits", "refusal must preserve edits")
check(vim.env.NVIM_WORKSPACE_TRUST_TOKEN == nil, "failed trust restart must clear token")
check(vim.env.NVIM_WORKSPACE_RESTART_CWD == nil, "failed restart must clear cwd marker")
vim.env.NVIM_WORKSPACE_TRUST_TOKEN = captured.token
check(not session.consume(root), "failed restart must revoke the grant on disk")
original_cmd("write")
fail_restart = nil
check(security.trust_once(), "saving must allow retrying Trust once")
check(vim.fn.readfile(file)[1] == "keep these edits", "saved content must survive retry")
session.revoke(captured.token)

check(security.trust_always(), "Always trust should start native restart")
check(probe() == "trusted|persistent|" .. root .. "|nil|nil", "Always trust must reach a fresh process")
check(
  probe({ NVIM_WORKSPACE_RESTART_CWD = "", NVIM_WORKSPACE_TRUST_TOKEN = "" })
    == "trusted|persistent|" .. root .. "|nil|nil",
  "persistent trust must survive a later independent launch"
)

security.initialize()
-- Review and workspace-boundary actions share this continuation path.
local continuation = "lua vim.g.restart_review = 'review with spaces'"
check(security.restart(continuation), "restart continuation should be accepted")
check(captured.command == "restart " .. continuation, "continuation must reach new server verbatim")
check(table.concat(captured.args, " ") == continuation, "parser must retain all continuation arguments")
check(security.enter_safe_mode(), "Safe Mode should use native restart")
check(probe() == "safe|forced|" .. root .. "|nil|nil", "Safe Mode must survive restart")
vim.env.NVIM_WORKSPACE_FORCE_SAFE = nil
security.initialize()

-- Renew session-only trust on subsequent config-managed restarts.
token = session.issue(root)
security.initialize()
check(security.reason == "session", "fixture must consume session trust")
check(security.restart(continuation), "session-trusted restart should work")
check(captured.token ~= token and #captured.token == 64, "restart must issue a fresh single-use token")
fail_restart = true
check(not security.restart(), "restart errors must propagate as failure")
check(vim.env.NVIM_WORKSPACE_TRUST_TOKEN == nil, "failed continuity restart must clear token")
vim.env.NVIM_WORKSPACE_TRUST_TOKEN = captured.token
check(not session.consume(root), "failed continuity restart must revoke grant")
session.revoke(token)
fail_restart = nil

local target = vim.env.NVIM_RESTART_TEST_ROOT .. "/target"
vim.fn.mkdir(target, "p")
target = vim.uv.fs_realpath(target)
local workspace_session = require("core.workspace_session")
local original_save = workspace_session.save
local saved_cwd, saves = nil, 0
workspace_session.save = function()
  saved_cwd, saves = vim.fn.getcwd(), saves + 1
  return true
end
vim.env.NVIM_WORKTREE_SESSION_RESTORE = "previous request"
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "another unsaved edit" })
captured = nil
local jumped, jump_error = worktrees.jump(target, { restore_session = true })
check(not jumped and jump_error:find("modified buffers", 1, true), "worktree jump must refuse modified buffers")
check(captured == nil and saves == 0 and vim.fn.getcwd() == root, "refusal must precede save, cwd change and restart")
check(vim.api.nvim_get_current_line() == "another unsaved edit", "worktree refusal must preserve edits")
original_cmd("write")
fail_restart = true
jumped, jump_error = worktrees.jump(target, { restore_session = true })
check(not jumped and jump_error:find("simulated restart failure", 1, true), "worktree restart failure must be reported")
check(saved_cwd == root, "source session must be saved before changing cwd")
check(captured.cwd == target, "worktree restart must start from target cwd")
check(captured.restore == target, "target restore request must be set before restart")
check(vim.fn.getcwd() == root, "failed worktree restart must restore source cwd")
check(vim.env.NVIM_WORKTREE_SESSION_RESTORE == "previous request", "failed restart must restore previous request")
fail_restart = nil
check(worktrees.jump(target, { restore_session = true }), "clean worktree jump should start restart")
check(captured.command == "restart" and saved_cwd == root, "jump must use native restart after saving source")
check(vim.env.NVIM_WORKTREE_SESSION_RESTORE == target, "jump must forward target restore request")

workspace_session.save = original_save
vim.cmd = original_cmd

-- Exercise the real buffer boundary in the trusted child process. The main
-- test runner bypasses that boundary and treats its own temp files as internal.
vim.env.NVIM_WORKSPACE_RESTART_CWD = nil
vim.env.NVIM_WORKTREE_SESSION_RESTORE = nil
vim.cmd.cd(vim.fn.fnameescape(root))
local child_dir = vim.fs.joinpath(root, "adc")
vim.fn.mkdir(child_dir, "p")
local child_file = vim.fs.joinpath(child_dir, "text.txt")
vim.fn.writefile({ "nested" }, child_file)
local redirects = 0
require("plugins.snacks.terminal").open_nvim = function() redirects = redirects + 1 end
local function check_local_file(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  check(vim.bo.buftype == "" and not vim.b.workspace_security_quarantined, "local file should stay editable")
  check(vim.b.workspace_security_root == root, "local file should use the exact trusted tab root")
  check(security.is_buffer_allowed(), "local file should retain workspace trust")
  vim.cmd.bwipeout()
end

security.initialize()
security.setup()
-- Bufferline pin restoration is covered in workspace_session.lua with plugins.
require("plugins.bufferline.pins").apply = function() return true end
check_local_file(child_file)
local child_root = vim.uv.fs_realpath(child_dir)
vim.cmd.cd(vim.fn.fnameescape(child_dir))
check(security.is_trusted() and security.current_root() == root, "a plain subdirectory must keep launch trust")
vim.cmd.cd(vim.fn.fnameescape(root))
check(security.set_tab_dir(child_dir, root), "a plain workspace should accept its own subdirectory")
vim.cmd.edit(vim.fn.fnameescape(child_file))
check(workspace_session.save({ quiet = true }), "save a plain workspace with a nested cwd")
check(security.set_tab_dir(root, root), "return to the launch directory")
check(workspace_session.restore({ quiet = true }), "restore should accept a nested non-Git cwd")
check(vim.fn.getcwd() == child_root, "restore should recover the nested cwd")

-- Rejected :cd must recover all three scopes, including local overrides
-- cleared by the native command before DirChanged runs.
vim.cmd.lcd(vim.fn.fnameescape(root))
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
vim.cmd.cd(vim.fn.fnameescape(target))
check(vim.fn.getcwd(-1, -1) == root, "a modified buffer should block the global directory change")
check(vim.fn.getcwd(-1, 0) == child_root and vim.fn.haslocaldir(-1, 0) == 1, "restore the tab directory")
check(vim.fn.getcwd() == root and vim.fn.haslocaldir() == 1, "restore the window directory")
check(vim.bo.modified and security.is_trusted(), "a blocked change should preserve edits and source trust")
vim.cmd("bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(root))

local db = require("plugins.database.db")
local original_probe = db.test_connection_async
local profile
db.test_connection_async = function(_, _, key) profile = key end
local parent_db = vim.fs.joinpath(vim.env.NVIM_RESTART_TEST_ROOT, ".db")
local root_db = vim.fs.joinpath(root, ".db")
local child_db = vim.fs.joinpath(child_dir, ".db")
vim.fn.writefile({ "outside=sqlite:///outside" }, parent_db)
vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(root, "query.sql")))
db.auto_bind()
check(not profile, "a root-level SQL file must never inherit the parent directory's profile")
vim.cmd.bwipeout()
vim.fn.writefile({ "project=sqlite:///project" }, root_db)
vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(child_dir, "query.sql")))
db.auto_bind()
check(profile == "project", "nested SQL should find the workspace root profile")
vim.fn.writefile({ "nearest=sqlite:///nearest" }, child_db)
db.auto_bind()
check(profile == "nearest", "the nearest profile inside the workspace should win")
vim.cmd.bwipeout()
db.test_connection_async = original_probe

vim.fn.mkdir(vim.fs.joinpath(root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(root, ".git", "HEAD"))
security.initialize()
-- On Windows dirname returns forward slashes and realpath returns backslashes.
-- Give the same parent two equivalent spellings on POSIX as well.
local dirname = vim.fs.dirname
if vim.fn.has("win32") == 0 then
  vim.fs.dirname = function(path)
    if path == child_dir then return root .. "/" end
    return dirname(path)
  end
end
check(security.resolve_root(child_file) == root, "Git parent discovery should return the canonical root")
check_local_file(child_file)
check_local_file(vim.fs.joinpath(child_dir, "new.txt"))
vim.fs.dirname = dirname
check(redirects == 0, "files in a trusted subdirectory should never open an isolated editor")

-- A mismatched launch in an isolated editor must not start another copy.
vim.fn.mkdir(vim.fs.joinpath(child_dir, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(child_dir, ".git", "HEAD"))
local restored, detail = workspace_session.restore({ quiet = true })
check(restored and detail == "partial", "restore the remaining file but skip the new checkout: " .. tostring(detail))
check(vim.fn.getcwd() == root, "a saved cwd in a new checkout should fall back to the original root")
check(vim.fn.bufnr(child_file) < 0 and redirects == 0, "preflight must skip the foreign file before bufload")
vim.env.NVIM_WORKSPACE_ISOLATED_FILE = child_file
security.initialize()
check(vim.env.NVIM_WORKSPACE_ISOLATED_FILE == nil, "the isolated launch marker should be consumed")
vim.cmd.edit(vim.fn.fnameescape(child_file))
local blocked = vim.api.nvim_get_current_buf()
check(vim.b.workspace_security_quarantined, "a nested repository must retain its own trust boundary")
check(vim.wait(1000, function() return not vim.api.nvim_buf_is_valid(blocked) end), "discard the blocked buffer")
check(redirects == 0, "an isolated editor must not redirect its launch file recursively")
vim.cmd.edit(vim.fn.fnameescape(child_file))
check(vim.wait(1000, function() return redirects == 1 end), "later cross-workspace edits should still isolate")

local tabs = require("core.workspace_tabs")
local owner = vim.api.nvim_get_current_tabpage()
check(security.admit_root(child_root, { persist = true }), "trust the test's secondary checkout")
local opened, open_error, secondary = tabs.open(child_root, child_root, { dashboard = false })
check(opened, "open the secondary checkout: " .. tostring(open_error))
vim.cmd.tcd(vim.fn.fnameescape(target))
check(vim.fn.getcwd() == child_root and security.current_root() == child_root, "refuse a mixed-workspace :tcd")
vim.cmd.lcd(vim.fn.fnameescape(target))
check(vim.fn.getcwd() == child_root and vim.fn.haslocaldir() == 0, "refuse a mixed-workspace :lcd")
vim.api.nvim_set_current_tabpage(owner)
check(vim.fn.getcwd() == root, "tab navigation should restore the primary cwd")
vim.api.nvim_set_current_tabpage(secondary)
check(vim.fn.getcwd() == child_root, "tab navigation should restore the secondary cwd")
vim.cmd = capture_restart
check(security.forget(), "forget the active checkout")
check(security.is_persistently_trusted(root), "forgetting another tab must preserve the launch workspace")
check(not security.is_persistently_trusted(child_root), "forget should remove only the active checkout")
check(vim.env.NVIM_WORKSPACE_FORCE_SAFE == child_root, "force Safe Mode for the selected checkout")
check(security.trust_always() and security.is_persistently_trusted(child_root), "trust the active checkout")
check(security.trust_once() and session.consume(child_root), "issue a single-use grant for the active checkout")
check(security.enter_safe_mode() and vim.env.NVIM_WORKSPACE_FORCE_SAFE == child_root, "target the active checkout")
vim.cmd = original_cmd

print(("Workspace restart tests passed: %d assertions"):format(assertions))
