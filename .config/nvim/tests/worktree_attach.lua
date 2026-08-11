local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local global_cwd = vim.fn.getcwd(-1, -1)
local owner_root = tabs.owner_root
local temp_root = vim.fn.tempname()
local first_root = vim.fs.joinpath(temp_root, "repo-first")
local second_root = vim.fs.joinpath(temp_root, "repo-second")
local third_root = vim.fs.joinpath(temp_root, "repo-third")

for _, root in ipairs({ first_root, second_root, third_root }) do
  vim.fn.mkdir(vim.fs.joinpath(root, ".git"), "p")
end
first_root = vim.uv.fs_realpath(first_root)
second_root = vim.uv.fs_realpath(second_root)
third_root = vim.uv.fs_realpath(third_root)

local ok, err = xpcall(function()
  for _, root in ipairs({ first_root, second_root, third_root }) do
    check(security.admit_root(root, { once = true }), "worktree should be trusted: " .. root)
  end

  local initial_tabs = #vim.api.nvim_list_tabpages()
  local attached, attach_error, attached_tab = tabs.attach(first_root, first_root, { dashboard = false })
  check(attached, "attach should succeed: " .. tostring(attach_error))
  check(attached_tab == original_tab, "attach should reuse the current tab")
  check(#vim.api.nvim_list_tabpages() == initial_tabs, "attach must not create a tab")
  check(tabs.root() == first_root, "attach should register the target root")
  check(vim.fn.getcwd() == first_root, "attach should set the target tab-local cwd")
  check(vim.fn.getcwd(-1, -1) == global_cwd, "attach must not change the process-global cwd")

  local modified_file = vim.fs.joinpath(first_root, "modified.lua")
  vim.fn.writefile({ "return true" }, modified_file)
  local modified_buf = vim.fn.bufadd(modified_file)
  vim.fn.bufload(modified_buf)
  vim.bo[modified_buf].buflisted = true
  vim.b[modified_buf].workspace_security_root = first_root
  vim.bo[modified_buf].modified = true
  local blocked, blocked_error = tabs.attach(second_root, second_root, { dashboard = false })
  check(not blocked, "attach should refuse a modified source workspace")
  check(type(blocked_error) == "string" and blocked_error:find("modified", 1, true) ~= nil,
    "modified-buffer refusal should explain the blocker")
  check(tabs.root() == first_root, "blocked attach must preserve the source root")
  vim.bo[modified_buf].modified = false
  vim.api.nvim_buf_delete(modified_buf, { force = true })

  local switched, switch_error, switched_tab = tabs.attach(second_root, second_root, { dashboard = false })
  check(switched, "attach should switch after blockers clear: " .. tostring(switch_error))
  check(switched_tab == original_tab, "successful attach should keep the current tab handle")
  check(tabs.root() == second_root, "successful attach should switch the root")
  check(#vim.api.nvim_list_tabpages() == initial_tabs, "repeated attach must not create a tab")

  local opened, open_error, separate_tab = tabs.open(third_root, third_root, { dashboard = false })
  check(opened, "separate worktree tab should open: " .. tostring(open_error))
  check(separate_tab ~= original_tab, "separate open should use another tab")
  vim.api.nvim_set_current_tabpage(original_tab)
  local focused, focus_error, focused_tab = tabs.attach(third_root, third_root, { dashboard = false })
  check(focused, "attaching an already-open worktree should focus it: " .. tostring(focus_error))
  check(focused_tab == separate_tab, "already-open worktree should keep its existing tab")
  check(vim.api.nvim_get_current_tabpage() == separate_tab, "existing worktree tab should become active")
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 1, "focusing an open worktree must not duplicate it")
end, debug.traceback)

for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
  if tabpage ~= original_tab then pcall(vim.api.nvim_set_current_tabpage, tabpage); pcall(vim.cmd, "tabclose!") end
end
if vim.api.nvim_tabpage_is_valid(original_tab) then
  vim.api.nvim_set_current_tabpage(original_tab)
  pcall(tabs.attach, owner_root, original_cwd, { dashboard = false })
end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Worktree attach tests passed: %d assertions"):format(assertions))
