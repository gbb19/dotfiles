-- lua/plugins/bufferline.lua
-- Add bufferline.nvim using built-in vim.pack (without web-devicons since icons are disabled)
vim.pack.add({ "https://github.com/akinsho/bufferline.nvim" })

local function route_kulala_result(callback)
  if vim.bo.filetype ~= "kulala_result" then return false end
  local win = require("plugins.kulala.results").ensure_editor_window()
  if win then
    callback()
  else
    require("core.notify").notify("kulala_result_locked", nil, { title = "Kulala Results", timeout = 1500 })
  end
  return true
end

-- Helper to safely switch buffers when current window is locked with winfixbuf
local function safe_buffer_switch(bufnr)
  if vim.wo.winfixbuf then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if not vim.wo[win].winfixbuf and vim.api.nvim_win_get_config(win).relative == "" then
        vim.api.nvim_set_current_win(win)
        vim.cmd("buffer " .. bufnr)
        return
      end
    end
    if route_kulala_result(function() vim.cmd("buffer " .. bufnr) end) then return end
    local cur_win = vim.api.nvim_get_current_win()
    vim.wo[cur_win].winfixbuf = false
    pcall(vim.cmd, "buffer " .. bufnr)
    if vim.api.nvim_win_is_valid(cur_win) then
      vim.wo[cur_win].winfixbuf = true
    end
    return
  end
  vim.cmd("buffer " .. bufnr)
end

local function safe_buffer_cycle(cmd)
  if vim.wo.winfixbuf then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if not vim.wo[win].winfixbuf and vim.api.nvim_win_get_config(win).relative == "" then
        vim.api.nvim_set_current_win(win)
        vim.cmd(cmd)
        return
      end
    end
    if route_kulala_result(function()
      -- The newly restored source buffer is already the intended alternate.
      if cmd ~= "b#" then vim.cmd(cmd) end
    end) then return end
    local cur_win = vim.api.nvim_get_current_win()
    vim.wo[cur_win].winfixbuf = false
    pcall(vim.cmd, cmd)
    if vim.api.nvim_win_is_valid(cur_win) then
      vim.wo[cur_win].winfixbuf = true
    end
    return
  end
  vim.cmd(cmd)
end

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
      left_mouse_command = safe_buffer_switch,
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
        return filetype ~= "dbout" and filetype ~= "kulala_result"
      end,

    },
  })
end

-- Buffer navigation keymaps
vim.keymap.set("n", "[b", function() safe_buffer_cycle("BufferLineCyclePrev") end, { desc = "Prev Buffer" })
vim.keymap.set("n", "]b", function() safe_buffer_cycle("BufferLineCycleNext") end, { desc = "Next Buffer" })

-- Quick toggle last active buffer
vim.keymap.set("n", "<leader><leader>", function() safe_buffer_cycle("b#") end, { desc = "Toggle Last Active Buffer" })

-- Direct jump to Buffer 1..9
for i = 1, 9 do
  vim.keymap.set("n", "<leader>" .. i, function()
    safe_buffer_cycle("BufferLineGoToBuffer " .. i)
  end, { desc = "Go to Buffer " .. i })
end

-- Buffer management keymaps (under <leader>b)
vim.keymap.set("n", "<leader>bd", function() Snacks.bufdelete() end, { desc = "Delete Buffer" })
vim.keymap.set("n", "<leader>bo", "<cmd>BufferLineCloseOthers<cr>", { desc = "Close Other Buffers" })
vim.keymap.set("n", "<leader>bp", "<cmd>BufferLineTogglePin<cr>", { desc = "Toggle Pin Buffer" })
vim.keymap.set("n", "<leader>bj", "<cmd>BufferLinePick<cr>", { desc = "Pick Buffer by Letter" })
