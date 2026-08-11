-- Add lualine.nvim using built-in vim.pack
vim.pack.add({
  "https://github.com/nvim-lualine/lualine.nvim",
})

local kulala_statusline = require("plugins.kulala.statusline")
local database_statusline = require("plugins.database.statusline")
local worktree_statusline = require("plugins.lualine.worktree")
local workspace_security = require("core.workspace_security")
local theme = require("plugins.theme")
local colors = theme.colors

local function highlight_color(group, attribute, fallback)
  local value = vim.api.nvim_get_hl(0, { name = group })[attribute]
  return value and string.format("#%06x", value) or fallback
end

local status_bg = highlight_color("Normal", "bg", colors.bg0)
local status_fg = highlight_color("Normal", "fg", colors.fg)
local status_muted = highlight_color("Comment", "fg", colors.muted)

local lualine_theme = {
  normal = {
    a = { fg = highlight_color("String", "fg", colors.green), bg = status_bg, gui = "bold" },
    b = { fg = status_muted, bg = status_bg },
    c = { fg = status_fg, bg = status_bg },
  },
  insert = {
    a = { fg = highlight_color("Function", "fg", colors.blue), bg = status_bg, gui = "bold" },
  },
  visual = {
    a = { fg = highlight_color("Keyword", "fg", colors.purple), bg = status_bg, gui = "bold" },
  },
  replace = {
    a = { fg = highlight_color("DiagnosticError", "fg", colors.red), bg = status_bg, gui = "bold" },
  },
  command = {
    a = { fg = highlight_color("DiagnosticWarn", "fg", colors.yellow), bg = status_bg, gui = "bold" },
  },
  terminal = {
    a = { fg = highlight_color("Title", "fg", colors.cyan), bg = status_bg, gui = "bold" },
  },
  inactive = {
    a = { fg = status_muted, bg = status_bg },
    b = { fg = status_muted, bg = status_bg },
    c = { fg = status_muted, bg = status_bg },
  },
}

-- Custom Git Blame component for statusline (displays quietly at the bottom)
local function git_blame()
  local blame = vim.b.gitsigns_blame_line
  if not blame or blame == "" then
    return ""
  end
  return blame
end

-- Configure lualine
local ok, lualine = pcall(require, "lualine")
if not ok then return end

lualine.setup({
  options = {
    theme = lualine_theme,
    globalstatus = true,   -- Force global statusline
    icons_enabled = true,
    component_separators = { left = "", right = "" },
    section_separators = { left = "", right = "" },
    disabled_filetypes = {
      statusline = { "DiffviewFiles", "DiffviewFileHistory", "qf" },
      winbar = {
        "DiffviewFiles",
        "DiffviewFileHistory",
        "diffview",
        "qf",
        "toggleterm",
        "terminal",
        "snacks_picker",
        "snacks_input",
        "overseer_list",
      },
    },
  },
  sections = {
    lualine_a = {
      {
        "mode",
        fmt = function(mode) return mode:sub(1, 3) end,
      },
    },
    lualine_b = {
      {
        worktree_statusline.status,
        icon = "󰉋",
        -- Worktree and branch are peer Git context; inherit the same muted
        -- lualine_b color instead of turning the worktree into an alert.
        cond = workspace_security.is_trusted,
      },
      {
        worktree_statusline.branch,
        icon = "",
        cond = workspace_security.is_trusted,
        fmt = function(branch) return worktree_statusline.compact_branch(branch) end,
      },
      {
        "diff",
        cond = workspace_security.is_trusted,
        symbols = { added = "+", modified = "~", removed = "-" },
      },
      {
        "diagnostics",
        symbols = { error = "E ", warn = "W ", info = "I ", hint = "H " },
      },
    },
    lualine_c = {},
    lualine_x = {
      {
        workspace_security.status,
        color = "DiagnosticWarn",
      },
      {
        kulala_statusline.status,
        cond = workspace_security.is_trusted,
        color = kulala_statusline.color,
      },
      {
        database_statusline.status,
        color = database_statusline.color,
      },
      {
        git_blame,
        color = "LualineGitBlame", -- Defined centrally in lua/plugins/theme.lua
      },
    },
    lualine_y = { "progress" },
    lualine_z = { "location" },
  },
  winbar = {
    lualine_c = {
      {
        "filename",
        path = 1,            -- Relative path
        separator = "",      -- No separator needed in winbar
        color = "WinbarPath",
      },
      {
        database_statusline.runtime,
        color = "WinBarNC",
      },
    },
  },
  inactive_winbar = {
    lualine_c = {
      {
        "filename",
        path = 1,
        color = "WinbarPath",
      },
      {
        database_statusline.runtime,
        color = "WinBarNC",
      },
    },
  },
})

if workspace_security.is_trusted() then worktree_statusline.setup() end

-- Force instant domain-status refresh when switching between buffers/windows.
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufWinEnter" }, {
  pattern = "*",
  callback = function()
    local ft = vim.bo.filetype
    if ft == "sql" or ft == "database_result" or ft == "database_explain" or ft == "http" or ft == "rest" then
      pcall(function() require("lualine").refresh() end)
    end
  end,
})
