local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local session_guard = require("core.session_guard")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local global_cwd = vim.fn.getcwd(-1, -1)
local initial_tabs = #vim.api.nvim_list_tabpages()
local temp_root = vim.fn.tempname()
local target_root = vim.fs.joinpath(temp_root, "repo-linked")
local target_cwd = vim.fs.joinpath(target_root, "packages", "app")
vim.fn.mkdir(vim.fs.joinpath(target_root, ".git"), "p")
vim.fn.mkdir(target_cwd, "p")
target_root = vim.uv.fs_realpath(target_root)
target_cwd = vim.uv.fs_realpath(target_cwd)

local ok, err = xpcall(function()
  check(not security.is_trusted(target_root), "an unrelated root should not start admitted")
  local admitted, admit_error = security.admit_root(target_root, { once = true })
  check(admitted, "explicit tab-session trust should admit a target: " .. tostring(admit_error))
  check(security.is_trusted(target_root), "the admitted root should be trusted for this process")

  local opened, open_error, target_tab = tabs.open(target_root, target_cwd, { dashboard = false })
  check(opened and target_tab ~= nil, "a trusted worktree tab should open: " .. tostring(open_error))
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 1, "opening should create exactly one tab")
  check(tabs.root() == target_root, "the new tab should own the target workspace root")
  check(vim.fn.getcwd() == target_cwd, "the new tab should use the preserved target tcd")
  check(vim.fn.getcwd(-1, -1) == global_cwd, "tcd must not change the process-global cwd")
  check(tabs.is_auxiliary(), "a non-owner worktree tab should be auxiliary")
  check(tabs.session_is_mixed(), "an auxiliary worktree tab should pause directory-owned sessions")
  check(not session_guard.pre_save(), "auto-session saves should be rejected while worktree tabs are open")
  check(not session_guard.pre_restore(), "auto-session restores should be rejected while worktree tabs are open")

  local reopened, reopen_error, reused_tab = tabs.open(target_root, target_root, { dashboard = false })
  check(reopened, "an existing worktree tab should be reusable: " .. tostring(reopen_error))
  check(reused_tab == target_tab, "opening the same worktree should focus its existing tab")
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 1, "reusing a worktree tab must not duplicate it")
  check(vim.fn.getcwd() == target_root, "reusing a tab should update its tab-local cwd")

  local target_file = vim.fs.joinpath(target_root, "tracked.lua")
  local clean_target_file = vim.fs.joinpath(target_root, "clean.lua")
  vim.fn.writefile({ "return true" }, target_file)
  vim.fn.writefile({ "return false" }, clean_target_file)
  local target_buf = vim.fn.bufadd(target_file)
  local clean_target_buf = vim.fn.bufadd(clean_target_file)
  vim.fn.bufload(target_buf)
  vim.fn.bufload(clean_target_buf)
  vim.bo[target_buf].buflisted = true
  vim.bo[clean_target_buf].buflisted = true
  vim.b[target_buf].workspace_security_root = target_root
  vim.b[clean_target_buf].workspace_security_root = target_root
  vim.bo[target_buf].modified = true
  check(tabs.buffer_belongs(target_buf), "a target buffer should belong to its worktree tab")
  require("plugins.bufferline")
  local buffer_filter = require("bufferline.config").get().options.custom_filter
  check(buffer_filter(target_buf), "Bufferline should show a target buffer in its owning worktree tab")
  local resume = require("plugins.snacks.resume")
  resume.clear()
  resume.state.files = { marker = target_root }

  vim.api.nvim_set_current_tabpage(original_tab)
  check(tabs.root() == tabs.owner_root, "returning should restore the owner workspace context")
  check(not tabs.buffer_belongs(target_buf), "the owner tab should reject auxiliary worktree buffers")
  check(not buffer_filter(target_buf), "Bufferline should hide auxiliary buffers from the owner tab")
  check(not resume.has("files"), "picker resume state should be namespaced by workspace root")
  check(vim.fn.getcwd() == original_cwd, "the owner tab cwd should remain unchanged")

  vim.api.nvim_set_current_tabpage(target_tab)
  vim.cmd("tabclose!")
  check(
    vim.wait(1000, function() return not vim.api.nvim_buf_is_valid(clean_target_buf) end, 20),
    "closing a worktree tab should wipe its unmodified hidden buffers"
  )
  vim.fn.bufload(target_buf)
  vim.bo[target_buf].buflisted = true
  vim.b[target_buf].workspace_security_root = target_root
  check(tabs.has_auxiliary_buffers(), "listed target buffers should keep the session guard active after tab close")
  vim.bo[target_buf].modified = false
  vim.api.nvim_buf_delete(target_buf, { force = true })
  check(not tabs.session_is_mixed(), "the session guard should clear after auxiliary tabs and buffers are gone")
  check(session_guard.pre_save(), "auto-session saves should resume in an isolated owner workspace")
end, debug.traceback)

if vim.api.nvim_tabpage_is_valid(original_tab) then vim.api.nvim_set_current_tabpage(original_tab) end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Worktree tab tests passed: %d assertions"):format(assertions))
