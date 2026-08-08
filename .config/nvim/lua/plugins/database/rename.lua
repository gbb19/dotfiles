-- In-memory database result renaming.

local M = {}

function M.rename_current_result()
  local bufnr = vim.api.nvim_get_current_buf()
  local entry = require("plugins.database.results").entry(bufnr)
  if not entry then return end

  vim.ui.input({
    prompt = "Enter new result name: ",
    default = entry.title,
  }, function(input)
    input = input and vim.trim(input) or ""
    if input == "" or not vim.api.nvim_buf_is_valid(bufnr) then return end
    if require("plugins.database.results").rename(bufnr, input) then
      require("core.notify").notify("db_result_renamed", input)
    end
  end)
end

function M.setup(bufnr)
  vim.keymap.set("n", "<leader>br", M.rename_current_result, {
    buffer = bufnr,
    desc = "Rename Result",
  })
end

return M
