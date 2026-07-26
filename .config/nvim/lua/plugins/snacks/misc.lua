-- Small utility picker mappings.

local M = {}

function M.setup(ensure_unfixed_window)
  vim.keymap.set("n", "<leader>fr", function()
    if not ensure_unfixed_window() then return end
    Snacks.picker.recent()
  end, { desc = "Recent Files" })
  vim.keymap.set("n", "<leader>fh", function()
    if not ensure_unfixed_window() then return end
    Snacks.picker.help()
  end, { desc = "Help Tags" })
  vim.keymap.set("n", "<leader>cd", function()
    if not ensure_unfixed_window() then return end
    Snacks.picker.diagnostics({ filter = { bufnr = 0 } })
  end, { desc = "Search Diagnostics (Current File)" })
  vim.keymap.set("n", "<leader>cD", function()
    if not ensure_unfixed_window() then return end
    Snacks.picker.diagnostics()
  end, { desc = "Search Diagnostics (Workspace)" })
end

return M
