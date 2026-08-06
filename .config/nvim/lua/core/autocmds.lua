vim.api.nvim_create_autocmd("TextYankPost", {
  group = vim.api.nvim_create_augroup("HighlightYank", { clear = true }),
  callback = function()
    vim.highlight.on_yank({
      higroup = "IncSearch",
      timeout = 150,
    })
  end,
})

-- A built-in TUI is a separate client process on Neovim 0.12+. When its
-- tmux pane disappears, the embedded server can otherwise be reparented to
-- launchd and keep all LSP children alive with no UI attached.
vim.api.nvim_create_autocmd("UILeave", {
  group = vim.api.nvim_create_augroup("WorkspaceProcessLifecycle", { clear = true }),
  callback = function()
    vim.schedule(function()
      if vim.v.exiting == 0 and #vim.api.nvim_list_uis() == 0 then vim.cmd("qa!") end
    end)
  end,
  desc = "Exit an embedded Neovim server after its last UI disconnects",
})

vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "TermClose" }, {
  group = vim.api.nvim_create_augroup("AutoReloadFiles", { clear = true }),
  callback = function()
    if vim.o.buftype == "" then vim.cmd("checktime") end
    if package.loaded["gitsigns"] and require("core.workspace_security").is_buffer_allowed(0) then
      pcall(function() require("gitsigns").refresh() end)
    end
    if package.loaded["lualine"] then
      pcall(function() require("lualine").refresh() end)
    end
  end,
})
