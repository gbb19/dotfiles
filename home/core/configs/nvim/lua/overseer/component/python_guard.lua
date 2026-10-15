---@type overseer.ComponentFileDefinition
return {
  desc = "Check Python task workspace trust and captured interpreter before start",
  params = {
    root = { type = "string" },
    python = { type = "string" },
  },
  constructor = function(params)
    return {
      on_pre_start = function()
        if not require("core.workspace_security").is_trusted(params.root) then
          require("core.notify").notify(
            "python_task_blocked",
            "Workspace is no longer trusted",
            { title = "Python Tasks" }
          )
          return false
        end
        if vim.fn.executable(params.python) ~= 1 then
          require("core.notify").notify("python_tool_missing", params.python, { title = "Python Tasks" })
          return false
        end
      end,
    }
  end,
}
