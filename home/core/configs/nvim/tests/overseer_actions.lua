require("plugins.overseer")
local overseer = require("overseer")
local actions = require("plugins.overseer.actions")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function finished(code, ephemeral)
  local task = overseer.new_task({
    name = "repeated task",
    cmd = "test",
    strategy = "test",
    components = { "on_exit_set_status" },
    ephemeral = ephemeral,
  })
  task:start()
  task.strategy:send_exit(code)
  return task
end

local success = finished(0)
local failure = finished(1)
local ephemeral = finished(0, true)
local running = overseer.new_task({ name = "running", cmd = "test", strategy = "test", components = {} })
running:start()
local pending = overseer.new_task({ name = "pending", cmd = "test", components = {} })

local original_select = vim.ui.select
local items, options, callback
vim.ui.select = function(selected_items, opts, cb)
  items, options, callback = selected_items, opts, cb
end

local ok, err = xpcall(function()
  local task_action_map = vim.fn.maparg("<leader>ta", "n", false, true)
  task_action_map.callback()
  check(#items == 5, "the action picker must include all repeated runs and ephemeral tasks")
  local ids = {}
  for _, task in ipairs(items) do
    ids[task.id] = true
    local label = options.format_item(task)
    check(label:find("#" .. task.id, 1, true) ~= nil, "picker entries must identify the task instance")
    check(label:find(task.status, 1, true) ~= nil, "picker entries must show task status")
  end
  check(ids[success.id] and ids[failure.id] and ids[ephemeral.id], "repeated task names must not be deduplicated")

  callback(failure)
  local dispose
  for _, action in ipairs(items) do
    if action.name == "dispose" then dispose = action end
  end
  check(dispose ~= nil, "selecting an instance should open its upstream action menu")
  callback(dispose)
  check(failure:is_disposed() and not success:is_disposed(), "dispose should target the selected run only")

  actions.select_task()
  local stale_callback = callback
  ephemeral:dispose(true)
  items = nil
  stale_callback(ephemeral)
  check(items == nil, "an automatically disposed entry must not open a stale action menu")
  stale_callback(nil)
  check(items == nil, "canceling the task picker must do nothing")

  local canceled = overseer.new_task({ name = "canceled", cmd = "test", strategy = "test", components = {} })
  canceled:start()
  canceled:stop()
  check(canceled:is_complete(), "stopped tasks should count as completed history")

  overseer.open()
  local clear_map = vim.fn.maparg("X", "n", false, true)
  local dispose_map = vim.fn.maparg("dd", "n", false, true)
  check(type(clear_map.callback) == "function", "the task list should expose X for clearing history")
  check(type(dispose_map.callback) == "function", "the upstream dd mapping should remain available")
  clear_map.callback()
  check(success:is_disposed() and canceled:is_disposed(), "X should clear successful and canceled history")
  check(running:is_running() and pending:is_pending(), "clearing history must preserve running and pending tasks")
  overseer.close()

  local latest_failure = finished(1)
  vim.fn.maparg("<leader>tx", "n", false, true).callback()
  check(latest_failure:is_disposed(), "leader tx should also clear failed history")
  check(#overseer.list_tasks() == 2, "only running and pending tasks should remain after clearing history")
  check(actions.clear_completed() == 0, "clearing an empty history should be harmless")

  -- Cover duplicate cleanup in one pass, rather than successive picker deletes.
  local first = finished(0)
  local second = finished(1)
  local third = finished(0, true)
  check(actions.clear_completed() == 3, "one cleanup should dispose every repeated run, including ephemeral tasks")
  check(first:is_disposed() and second:is_disposed() and third:is_disposed(), "all duplicate history should be removed")
end, debug.traceback)

vim.ui.select = original_select
overseer.close()
for _, task in ipairs(overseer.list_tasks({ include_ephemeral = true })) do
  task:dispose(true)
end
if not ok then error(err) end

print(("Overseer action tests passed: %d assertions"):format(assertions))
