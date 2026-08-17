local function actions()
  require("plugins.diffview")
  return require("plugins.diffview.actions")
end

local function with_actions(callback)
  if not require("core.workspace_security").require_trusted("Git diff and history") then return end
  callback(actions())
end

vim.api.nvim_create_user_command("DiffviewOpen", function(opts)
  with_actions(function(module)
    vim.api.nvim_del_user_command("DiffviewOpen")
    module.open_command("DiffviewOpen " .. opts.args)
  end)
end, { nargs = "*" })

vim.api.nvim_create_user_command("DiffviewFileHistory", function(opts)
  with_actions(function(module)
    vim.api.nvim_del_user_command("DiffviewFileHistory")
    local range = opts.range > 0 and ("%d,%d"):format(opts.line1, opts.line2) or ""
    module.open_command(range .. "DiffviewFileHistory " .. opts.args)
  end)
end, { nargs = "*", range = true })

vim.api.nvim_create_user_command("DiffviewResetBase", function()
  with_actions(function(module) module.reset_base() end)
end, {})

vim.keymap.set("n", "<leader>gD", function()
  with_actions(function(module) module.open_command("DiffviewOpen") end)
end, { desc = "Open Git Diffview" })

vim.keymap.set("n", "<leader>gx", function()
  with_actions(function(module) module.close() end)
end, { desc = "Close Git Diffview" })

vim.keymap.set("n", "<leader>gV", function()
  with_actions(function(module) module.toggle_highlight(vim.api.nvim_get_current_buf()) end)
end, { desc = "Toggle Git Diff Highlight" })

vim.keymap.set("n", "<leader>gl", function()
  with_actions(function(module) module.open_line_history() end)
end, { desc = "List Line History (Diffview)" })

vim.keymap.set("n", "<leader>gL", function()
  with_actions(function(module) module.open_file_history() end)
end, { desc = "List File History (Diffview)" })

vim.keymap.set("n", "<leader>gh", function()
  with_actions(function(module) module.open_project_history() end)
end, { desc = "List Project History (Diffview)" })

vim.keymap.set("n", "<leader>gov", function()
  with_actions(function(module) module.open_branch_diff() end)
end, { desc = "View PR / Branch Diff (Diffview)" })

vim.keymap.set("n", "<leader>goh", function()
  with_actions(function(module) module.open_branch_history() end)
end, { desc = "View File PR History" })

vim.keymap.set("n", "<leader>gm", function()
  with_actions(function(module) module.open_line_feature_diff() end)
end, { desc = "View Merge/Feature Diff for Current Line" })
