local M = {}

---Select a task instance, including repeated runs with the same name.
function M.select_task()
  local overseer = require("overseer")
  local tasks = overseer.list_tasks({ unique = false, include_ephemeral = true })
  if #tasks == 0 then
    require("core.notify").notify("overseer_tasks_none", nil, { title = "Overseer" })
    return
  end

  vim.ui.select(tasks, {
    prompt = "Select task instance",
    kind = "overseer_task",
    format_item = function(task) return ("#%d [%s] %s"):format(task.id, task.status, task.name) end,
  }, function(task)
    -- Automatic cleanup can dispose an entry while the picker is open.
    if task and not task:is_disposed() then overseer.run_action(task) end
  end)
end

---Remove completed history entries without stopping running or pending tasks.
---@return integer cleared
function M.clear_completed()
  local tasks = require("overseer").list_tasks({ unique = false, include_ephemeral = true })
  local cleared = 0
  for _, task in ipairs(tasks) do
    if task:is_complete() and not task:is_disposed() and task:dispose(true) then cleared = cleared + 1 end
  end
  require("core.notify").notify(
    "overseer_tasks_cleared",
    ("Cleared %d completed task(s)"):format(cleared),
    { title = "Overseer" }
  )
  return cleared
end

return M
