local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local session = require("core.workspace_session")
local lifecycle = require("core.workspace_lsp")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function quit_closes_tab(command)
  local tabpage = vim.api.nvim_get_current_tabpage()
  local keys = vim.api.nvim_replace_termcodes(":" .. (command or "q") .. "<CR>", true, false, true)
  vim.api.nvim_feedkeys(keys, "xt", false)
  return not vim.api.nvim_tabpage_is_valid(tabpage)
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local primary_root = tabs.owner_root
local candidate_file = vim.uv.fs_realpath(vim.fs.joinpath(vim.fn.stdpath("config"), "init.lua"))
if not candidate_file or not candidate_file:find(primary_root, 1, true) then
  candidate_file = vim.uv.fs_realpath("init.lua")
end
local primary_file = candidate_file
local temp_root = vim.fn.tempname()
local auxiliary_root = vim.fs.joinpath(temp_root, "primary-dormancy-worktree")
local state_directory = vim.fs.joinpath(temp_root, "sessions")
vim.fn.mkdir(vim.fs.joinpath(auxiliary_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(auxiliary_root, ".git", "HEAD"))
auxiliary_root = vim.uv.fs_realpath(auxiliary_root)
session.setup({ directory = state_directory })

local auxiliary_tab
local reopened_primary
local original_stop_orphaned = lifecycle.stop_orphaned
local ok, err = xpcall(function()
  vim.cmd("edit " .. vim.fn.fnameescape(primary_file))
  local primary_buf = vim.api.nvim_get_current_buf()
  vim.b[primary_buf].workspace_security_root = primary_root

  check(security.admit_root(auxiliary_root, { once = true }), "the dormancy worktree should be trusted")
  local opened, open_error
  opened, open_error, auxiliary_tab = tabs.open(auxiliary_root, auxiliary_root, { dashboard = false })
  check(opened and auxiliary_tab ~= nil, "the dormancy worktree should open: " .. tostring(open_error))

  local cleanup_roots = {}
  lifecycle.stop_orphaned = function(root, opts)
    cleanup_roots[root] = opts.root_active(root) and "active" or "orphan"
    return 1
  end

  vim.api.nvim_set_current_tabpage(original_tab)
  check(quit_closes_tab("quit"), "closing primary should remove its native tab while an auxiliary tab remains")
  check(
    vim.wait(1000, function() return cleanup_roots[primary_root] ~= nil end, 20),
    "closing primary should run its orphan LSP cleanup"
  )
  lifecycle.stop_orphaned = original_stop_orphaned

  check(cleanup_roots[primary_root] == "orphan", "closed primary should no longer count as an active workspace root")
  check(tabs.owner_root == primary_root, "primary dormancy must retain the process owner_root identity")
  check(not vim.api.nvim_buf_is_valid(primary_buf), "primary dormancy should release its clean hidden buffers")
  check(vim.uv.fs_stat(session._state_path(primary_root)) ~= nil, "closing primary should save its workspace session")
  check(tabs.root() == auxiliary_root, "closing primary should leave the auxiliary workspace active")

  local reopened, reopen_error
  reopened, reopen_error, reopened_primary = tabs.open(primary_root, primary_root, { dashboard = false })
  check(
    reopened and reopened_primary ~= nil,
    "primary should reopen from its retained identity: " .. tostring(reopen_error)
  )
  local restored, restore_error = session.restore({ quiet = true })
  check(restored, "reopened primary should restore its saved session: " .. tostring(restore_error))
  check(vim.api.nvim_buf_get_name(0) == primary_file, "reopened primary should recover its saved active buffer")
end, debug.traceback)

lifecycle.stop_orphaned = original_stop_orphaned
if auxiliary_tab and vim.api.nvim_tabpage_is_valid(auxiliary_tab) then
  vim.api.nvim_set_current_tabpage(auxiliary_tab)
  pcall(vim.cmd, "tabclose!")
end
if reopened_primary and vim.api.nvim_tabpage_is_valid(reopened_primary) then
  vim.api.nvim_set_current_tabpage(reopened_primary)
elseif vim.api.nvim_tabpage_is_valid(original_tab) then
  vim.api.nvim_set_current_tabpage(original_tab)
end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Primary workspace dormancy tests passed: %d assertions"):format(assertions))
