-- lua/plugins/bufferline.lua
-- Add bufferline.nvim using built-in vim.pack (without web-devicons since icons are disabled)
vim.pack.add({ "https://github.com/akinsho/bufferline.nvim" })
local navigation = require("plugins.bufferline.navigation")

local ok, bufferline = pcall(require, "bufferline")
if ok then
  bufferline.setup({
    options = {
      mode = "buffers",
      style_preset = "minimal",
      always_show_bufferline = true,
      show_buffer_icons = false,       -- Disable icons to match our clean iconless theme
      show_buffer_close_icons = false, -- Disable tab close buttons
      show_close_icon = false,         -- Disable global close button
      show_tab_indicators = false,
      separator_style = "thin",        -- Simple thin vertical line as separator
      diagnostics = false,             -- Disable diagnostics on tabs to remove icons/numbers
      indicator = {
        style = "none",                -- Disable the highlighted color bar on the active tab
      },
      modified_icon = "*",             -- Use clean asterisk '*' instead of circle icons for unsaved files
      left_mouse_command = navigation.switch,
      groups = {
        items = {
          require("bufferline.groups").builtin.pinned:with({ icon = "P " }),
        },
      },
      custom_filter = function(buf_number)
        if not buf_number or not vim.api.nvim_buf_is_valid(buf_number) then
          return false
        end
        -- Result panes own their navigation/history and should not mix with file buffers.
        local filetype = vim.bo[buf_number].filetype
        return filetype ~= "database_result" and filetype ~= "kulala_result"
      end,

    },
  })
end

-- Buffer navigation keymaps
vim.keymap.set("n", "[b", function() navigation.cycle("BufferLineCyclePrev") end, { desc = "Prev Buffer" })
vim.keymap.set("n", "]b", function() navigation.cycle("BufferLineCycleNext") end, { desc = "Next Buffer" })

-- Quick toggle last active buffer
vim.keymap.set("n", "<leader><leader>", function() navigation.cycle("b#") end, { desc = "Toggle Last Active Buffer" })

-- Direct jump to Buffer 1..9
for i = 1, 9 do
  vim.keymap.set("n", "<leader>" .. i, function()
    navigation.cycle("BufferLineGoToBuffer " .. i)
  end, { desc = "Go to Buffer " .. i })
end

-- Buffer management keymaps (under <leader>b)
vim.keymap.set("n", "<leader>bd", navigation.delete, { desc = "Delete Buffer" })
vim.keymap.set("n", "<leader>bo", "<cmd>BufferLineCloseOthers<cr>", { desc = "Close Other Buffers" })
vim.keymap.set("n", "<leader>bp", "<cmd>BufferLineTogglePin<cr>", { desc = "Toggle Pin Buffer" })
vim.keymap.set("n", "<leader>bj", "<cmd>BufferLinePick<cr>", { desc = "Pick Buffer by Letter" })
