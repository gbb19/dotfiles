local actions = require("plugins.diffview.actions")
local git_branches = require("core.git.branches")
local git_repo = require("core.git.repo")
local snacks = require("snacks")
local picker_async = require("snacks.picker.util.async")
local original_picker = snacks.picker

local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local picker_ready = false
vim.defer_fn(function() picker_ready = true end, 20)
check(vim.wait(1000, function() return picker_ready end, 10), "Snacks picker setup should settle before stubbing it")

local original_open_command = actions.open_command
local original_context_async = git_repo.context_async
local original_list_async = git_branches.list_async
local original_highlights = package.loaded["plugins.diffview.review_highlights"]

local context_calls = 0
git_repo.context_async = function(_, callback)
  context_calls = context_calls + 1
  vim.schedule(function() callback({ root = "/repo", branch = "main" }) end)
  return function() end
end

local picker_config
local fake_picker = {
  closed = false,
  close = function(self) self.closed = true end,
}
snacks.picker = function(config)
  picker_config = config
  return fake_picker
end

package.loaded["plugins.diffview.review_highlights"] = { start = function() end }

local branch_requests = {}
git_branches.list_async = function(_, callback)
  local request = { callback = callback, cancelled = false }
  branch_requests[#branch_requests + 1] = request
  return function() request.cancelled = true end
end

local function start_finder()
  local request_count = #branch_requests
  local finder_context = {
    picker = fake_picker,
    filter = { filter = function(_, items) return items end },
  }
  local finder = picker_config.finder(picker_config, finder_context)
  local items = {}
  local task = picker_async.new(function()
    finder_context.async = picker_async.running()
    finder(function(item) items[#items + 1] = item end)
  end)
  check(
    vim.wait(1000, function() return #branch_requests > request_count and task:running() end, 10),
    "Diffview branch finder should start asynchronous branch discovery"
  )
  vim.wait(20)
  return task, items, branch_requests[#branch_requests]
end

actions.open_command = function() return {} end
actions.open_branch_diff()
check(
  context_calls == 1 and picker_config == nil,
  "branch action should await repository context before opening picker"
)
check(
  vim.wait(1000, function() return picker_config ~= nil end, 10),
  "branch action should open its picker after asynchronous context discovery"
)

local success_task, success_items, success_request = start_finder()
check(#success_items == 0, "branch finder should not yield items before Git completes")
vim.defer_fn(function()
  success_request.callback({ { branch = "main", text = "main", is_remote = false } })
end, 10)
check(
  vim.wait(1000, function() return #success_items == 1 end, 10),
  "branch finder should resume and yield items after Git completes"
)
check(not success_task:running(), "branch finder should finish after yielding discovered items")
check(success_items[1] and success_items[1].branch == "main", "branch finder should preserve discovered branch data")

local aborted_task, aborted_items, aborted_request = start_finder()
vim.defer_fn(function() aborted_task:abort() end, 10)
check(
  vim.wait(1000, function() return aborted_request.cancelled end, 10),
  "aborting branch finder should cancel branch discovery"
)
aborted_request.callback({ { branch = "late", text = "late", is_remote = false } })
vim.wait(100)
check(#aborted_items == 0, "aborted branch finder should suppress late items")

local original_tab = vim.api.nvim_get_current_tabpage()
local stale_tab_task, stale_tab_items, stale_tab_request = start_finder()
vim.cmd("tabnew")
vim.defer_fn(
  function() stale_tab_request.callback({ { branch = "stale-tab", text = "stale-tab", is_remote = false } }) end,
  10
)
vim.wait(100)
check(#stale_tab_items == 0, "branch finder should suppress results after a tab change")
vim.cmd("tabclose")
check(vim.api.nvim_get_current_tabpage() == original_tab, "stale-tab test should restore the original tab")
check(not stale_tab_task:running(), "stale-tab branch finder should finish without yielding")

local original_cwd = vim.fn.getcwd()
local stale_cwd_task, stale_cwd_items, stale_cwd_request = start_finder()
vim.cmd("lcd /tmp")
vim.defer_fn(
  function() stale_cwd_request.callback({ { branch = "stale-cwd", text = "stale-cwd", is_remote = false } }) end,
  10
)
vim.wait(100)
check(#stale_cwd_items == 0, "branch finder should suppress results after a cwd change")
vim.cmd("lcd " .. vim.fn.fnameescape(original_cwd))
check(vim.fn.getcwd() == original_cwd, "stale-cwd test should restore the original cwd")
check(not stale_cwd_task:running(), "stale-cwd branch finder should finish without yielding")

fake_picker.closed = false
local cached_view
actions.open_command = function()
  cached_view = {}
  return cached_view
end
picker_config.confirm(fake_picker, { branch = "origin/main" })
check(
  cached_view and cached_view._dotfiles_branch_cache_key == "/repo:main",
  "branch diff should attach its repository cache key to the created view"
)

local request_count_before_cache = #branch_requests
local opened_from_cache = false
actions.open_command = function()
  opened_from_cache = true
  return {}
end
actions.open_branch_diff()
check(vim.wait(1000, function() return opened_from_cache end, 10), "cached base branch should reopen without a picker")
check(#branch_requests == request_count_before_cache, "cached base branch should not start another branch discovery")

local original_workspace_tabs = package.loaded["core.workspace_tabs"]
local original_diffview_lib = package.loaded["diffview.lib"]
local original_plugins_diffview = package.loaded["plugins.diffview"]
local original_get_current_tabpage = vim.api.nvim_get_current_tabpage
local original_tabpage_is_valid = vim.api.nvim_tabpage_is_valid
local original_cmd = vim.cmd
local fake_tab = 1001
local close_command
package.loaded["core.workspace_tabs"] = {
  is_transient = function(tabpage) return tabpage == fake_tab end,
  kind = function() return "diffview" end,
  parent = function() end,
  effective_workspace_tab = function() end,
  root = function() return "/repo" end,
}
package.loaded["diffview.lib"] = { get_current_view = function() return cached_view end }
package.loaded["plugins.diffview"] = {}
vim.api.nvim_get_current_tabpage = function() return fake_tab end
vim.api.nvim_tabpage_is_valid = function(tabpage) return tabpage == fake_tab end
vim.cmd = function(command) close_command = command end
local context_calls_before_close = context_calls
check(actions.close(), "closing a Diffview view should remain synchronous")
check(close_command == "DiffviewClose", "close should issue DiffviewClose immediately")
check(context_calls == context_calls_before_close, "close should not run repository discovery")
check(cached_view._dotfiles_branch_cache_key == nil, "close should clear the view's exact cache key")

package.loaded["core.workspace_tabs"] = original_workspace_tabs
package.loaded["diffview.lib"] = original_diffview_lib
package.loaded["plugins.diffview"] = original_plugins_diffview
vim.api.nvim_get_current_tabpage = original_get_current_tabpage
vim.api.nvim_tabpage_is_valid = original_tabpage_is_valid
vim.cmd = original_cmd

picker_config = nil
actions.open_branch_diff()
check(
  vim.wait(1000, function() return picker_config ~= nil end, 10),
  "cleared branch cache should require a new picker"
)

snacks.picker = original_picker
actions.open_command = original_open_command
git_repo.context_async = original_context_async
git_branches.list_async = original_list_async
package.loaded["plugins.diffview.review_highlights"] = original_highlights

if #failures > 0 then
  io.stderr:write(
    ("Diffview async action test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Diffview async action test passed: %d assertions"):format(assertions))
