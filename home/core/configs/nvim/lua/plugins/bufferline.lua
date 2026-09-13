-- lua/plugins/bufferline.lua
-- Add bufferline.nvim using built-in vim.pack (without web-devicons since icons are disabled)
require("core.packages").add("bufferline")
local navigation = require("plugins.bufferline.navigation")
local workspace_tabs = require("plugins.bufferline.workspace_tabs")

local ok, bufferline = pcall(require, "bufferline")
if ok then
  bufferline.setup({
    highlights = function(defaults)
      local border = {
        attribute = "fg",
        highlight = "UiBorder",
      }
      local highlights = defaults.highlights
      local panel_bg = {
        attribute = "bg",
        highlight = "TabLine",
      }

      -- Match Zed's tab strip with color blocks instead of terminal underlines:
      -- inactive areas share the panel background while the selected buffer
      -- keeps the editor background.
      for name, highlight in pairs(highlights) do
        local selected = name:match("_selected$") ~= nil
        if selected then
          highlight.bold = true
          highlight.italic = false
        elseif name ~= "group_label" then
          highlight.bg = panel_bg
        end
      end

      -- Keep the thin separators visible against each buffer state.
      highlights.separator.fg = border
      highlights.separator_visible.fg = border
      highlights.separator_selected.fg = border
      highlights.tab_separator.fg = border
      highlights.tab_separator_selected.fg = border

      return highlights
    end,
    options = {
      mode = "buffers",
      style_preset = "minimal",
      themable = false, -- Native ColorScheme refresh resolves the shared highlight references above
      always_show_bufferline = true,
      show_buffer_icons = false, -- Disable icons to match our clean iconless theme
      show_buffer_close_icons = false, -- Disable tab close buttons
      show_close_icon = false, -- Disable global close button
      -- Native indicators include plugin-owned tabs such as Diffview. Render
      -- only registered workspace tabs through Bufferline's public custom area.
      show_tab_indicators = false,
      custom_areas = {
        right = workspace_tabs.render,
      },
      separator_style = "thin", -- Edge-aligned separators without a full-cell gap
      diagnostics = false, -- Disable diagnostics on tabs to remove icons/numbers
      indicator = {
        style = "none", -- Disable the highlighted color bar on the active tab
      },
      modified_icon = "*", -- Use clean asterisk '*' instead of circle icons for unsaved files
      name_formatter = function(buf)
        if vim.b[buf.bufnr].workspace_tab_placeholder == true then
          local tabs = require("core.workspace_tabs")
          local root = tabs.buffer_root(buf.bufnr)
          local tabpage = root and tabs.find(root) or tabs.effective_workspace_tab()
          return (tabpage and tabs.label(tabpage)) or "Workspace"
        end
      end,
      left_mouse_command = navigation.switch,
      groups = {
        items = {
          require("bufferline.groups").builtin.pinned:with({ icon = "P " }),
        },
      },
      custom_filter = function(buf_number)
        if not buf_number or not vim.api.nvim_buf_is_valid(buf_number) then return false end
        -- Result panes own their navigation/history and should not mix with file buffers.
        local filetype = vim.bo[buf_number].filetype
        return filetype ~= "database_result"
          and filetype ~= "kulala_result"
          and require("core.workspace_tabs").buffer_belongs(buf_number)
      end,
    },
  })
end

navigation.setup()

-- Buffer navigation keymaps
vim.keymap.set("n", "[b", function() navigation.cycle("BufferLineCyclePrev") end, { desc = "Prev Buffer" })
vim.keymap.set("n", "]b", function() navigation.cycle("BufferLineCycleNext") end, { desc = "Next Buffer" })

-- Quick toggle last active buffer
vim.keymap.set("n", "<leader><leader>", function() navigation.cycle("b#") end, { desc = "Toggle Last Active Buffer" })

-- Direct jump to Buffer 1..9
for i = 1, 9 do
  vim.keymap.set(
    "n",
    "<leader>" .. i,
    function() navigation.cycle("BufferLineGoToBuffer " .. i) end,
    { desc = "Go to Buffer " .. i }
  )
end

-- Buffer management keymaps (under <leader>b)
vim.keymap.set("n", "<leader>bd", navigation.delete, { desc = "Delete Buffer" })
vim.keymap.set("n", "<leader>bo", navigation.close_others, { desc = "Close Other Unpinned Buffers" })
vim.keymap.set("n", "<leader>bp", function()
  local pinned, err = require("plugins.bufferline.pins").toggle()
  if not pinned then vim.notify(err, vim.log.levels.ERROR, { title = "Bufferline" }) end
end, { desc = "Toggle Pin Buffer" })
vim.keymap.set("n", "<leader>bj", "<cmd>BufferLinePick<cr>", { desc = "Pick Buffer by Letter" })
