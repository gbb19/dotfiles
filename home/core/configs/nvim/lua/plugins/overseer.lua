-- Add overseer.nvim using built-in vim.pack
if not require("core.workspace_security").require_trusted("Project tasks") then return end

require("core.packages").add("overseer")

-- Configure overseer
local ok, overseer = pcall(require, "overseer")
if ok then
  overseer.setup({
    -- DAP enables this explicitly after both plugins are loaded.
    dap = false,
    -- Scan only vscode tasks and general shell scripts, excluding heavy autodetected npm scripts
    templates = { "vscode", "shell" },
    -- Explicitly disable auto-detected templates to prevent clutter
    disable_template_modules = { "overseer.template.npm", "overseer.template.deno" },
    component_aliases = {
      default = {
        "on_exit_set_status",
        "on_complete_notify",
        { "on_complete_dispose", require_view = { "SUCCESS", "FAILURE" } },
        -- Show the new task's output immediately, while keeping editor focus.
        { "open_output", on_start = "always", direction = "dock", focus = false },
      },
    },
    task_list = {
      direction = "bottom",
      min_height = 14,
      max_height = 18,
      -- Keep upstream keymaps (including dd to dispose the selected task).
      keymaps = {
        ["X"] = {
          function() require("plugins.overseer.actions").clear_completed() end,
          desc = "Clear completed tasks",
        },
      },
    },
  })

  -- Keep VS Code task discovery and task cwd inside this checkout. This is
  -- especially important for worktrees nested below the primary repository.
  require("plugins.overseer.workspace").install(overseer)
  require("plugins.python.tasks").setup(overseer)

  -- Override Overseer's VS Code variable resolver for selectedText to prevent context loss
  local ok_vars, vscode_vars = pcall(require, "overseer.vscode.variables")
  if ok_vars then vscode_vars.get_selected_text = function() return vim.g.overseer_selected_text or "" end end
end

-- Global keymaps remain lazy-loaders in lua/core/keymaps/overseer.lua.
