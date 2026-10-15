require("plugins.overseer")
local overseer = require("overseer")
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end
local function list_windows()
  return vim.tbl_filter(
    function(winid) return vim.bo[vim.api.nvim_win_get_buf(winid)].filetype == "OverseerList" end,
    vim.api.nvim_tabpage_list_wins(0)
  )
end
local function output_visible(task)
  return vim
    .iter(vim.api.nvim_tabpage_list_wins(0))
    :any(function(winid) return vim.api.nvim_win_get_buf(winid) == task:get_bufnr() end)
end
local editor = vim.api.nvim_get_current_win()
local first = overseer.new_task({ name = "first", cmd = "test", strategy = "test" })
local second = overseer.new_task({
  name = "second",
  cmd = "test",
  strategy = "test",
  components = { "default", "on_output_quickfix" },
})

local ok, err = xpcall(function()
  check(#list_windows() == 0, "loading Overseer and creating pending tasks should not open the list")
  check(first:start(), "first task should start")
  check(#list_windows() == 1, "running a task should automatically open its list")
  check(output_visible(first), "running a task should immediately display its output")
  check(vim.api.nvim_get_current_win() == editor, "automatic output should preserve editor focus")
  local windows = #vim.api.nvim_tabpage_list_wins(0)
  check(second:start(), "second task should start")
  vim.wait(50)
  check(
    #list_windows() == 1 and #vim.api.nvim_tabpage_list_wins(0) == windows,
    "another run should reuse the existing dock"
  )
  check(output_visible(second), "an existing dock should follow the newly started task, including quickfix tasks")
  check(vim.api.nvim_get_current_win() == editor, "subsequent starts should also preserve editor focus")
  overseer.close()
  check(#list_windows() == 0, "users should still be able to hide the task list")
  check(first:is_running() and second:is_running(), "hiding the dock must not stop tasks")
  first:stop()
  check(first:restart(), "an existing task should restart")
  check(#list_windows() == 1 and output_visible(first), "restarting after hiding the dock should reopen the output")
end, debug.traceback)

overseer.close()
first:dispose(true)
second:dispose(true)
if not ok then error(err) end
print(("Overseer automatic output tests passed: %d assertions"):format(assertions))
