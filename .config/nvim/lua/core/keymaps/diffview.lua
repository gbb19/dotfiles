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
    module.open_command("DiffviewFileHistory " .. opts.args)
  end)
end, { nargs = "*" })

vim.api.nvim_create_user_command("DiffviewResetBase", function()
  with_actions(function(module) module.reset_base() end)
end, {})

vim.keymap.set("n", "<leader>gD", function()
  -- Do not enumerate untracked directories here. Large generated folders
  -- (for example package stores or seed data) can make the status scan look
  -- like Neovim has frozen. Use an explicit path or `:DiffviewOpen -u` when
  -- untracked files are intentionally needed.
  with_actions(function(module) module.open_command("DiffviewOpen -uno") end)
end, { desc = "Open Git Diffview" })

vim.keymap.set("n", "<leader>gx", function()
  with_actions(function(module) module.close() end)
end, { desc = "Close Git Diffview" })

vim.keymap.set("n", "<leader>gh", function()
  with_actions(function(module) module.open_command("DiffviewFileHistory --first-parent %") end)
end, { desc = "List File History (current file, clean)" })

vim.keymap.set("n", "<leader>gH", function()
  with_actions(function(module) module.open_command("DiffviewFileHistory --first-parent") end)
end, { desc = "List Project History (clean)" })

vim.keymap.set("n", "<leader>gov", function()
  with_actions(function(module) module.open_branch_diff() end)
end, { desc = "View PR / Branch Diff (Diffview)" })

vim.keymap.set("n", "<leader>goh", function()
  with_actions(function(module) module.open_branch_history() end)
end, { desc = "View File PR History" })

vim.keymap.set("n", "<leader>gm", function()
  with_actions(function(module) module.open_line_feature_diff() end)
end, { desc = "View Merge/Feature Diff for Current Line" })
