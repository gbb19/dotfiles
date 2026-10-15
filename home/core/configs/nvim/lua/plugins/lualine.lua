-- Add lualine.nvim using built-in vim.pack
require("core.packages").add("lualine")

local hurl_statusline = require("plugins.hurl.statusline")
local database_statusline = require("plugins.database.statusline")
local worktree_statusline = require("plugins.lualine.worktree")
local python_statusline = require("plugins.python.statusline")
local workspace_security = require("core.workspace_security")
local function lualine_theme()
  local colors = require("core.theme").palette()
  local color = require("core.theme.palette").color
  local bg, fg, muted = colors.bg, colors.fg, colors.muted
  return {
    normal = {
      a = { fg = color("String", "fg", colors.green), bg = bg, gui = "bold" },
      b = { fg = muted, bg = bg },
      c = { fg = fg, bg = bg },
    },
    insert = { a = { fg = color("Function", "fg", colors.blue), bg = bg, gui = "bold" } },
    visual = { a = { fg = color("Keyword", "fg", colors.purple), bg = bg, gui = "bold" } },
    replace = { a = { fg = color("DiagnosticError", "fg", colors.red), bg = bg, gui = "bold" } },
    command = { a = { fg = color("DiagnosticWarn", "fg", colors.yellow), bg = bg, gui = "bold" } },
    terminal = { a = { fg = color("Title", "fg", colors.cyan), bg = bg, gui = "bold" } },
    inactive = {
      a = { fg = muted, bg = bg },
      b = { fg = muted, bg = bg },
      c = { fg = muted, bg = bg },
    },
  }
end
-- Custom Git Blame component for statusline (displays quietly at the bottom)
local function git_blame()
  local blame = vim.b.gitsigns_blame_line
  if not blame or blame == "" then return "" end
  return blame
end

-- Configure lualine
local ok, lualine = pcall(require, "lualine")
if not ok then return end

lualine.setup({
  options = {
    theme = lualine_theme,
    globalstatus = true, -- Force global statusline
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
        hurl_statusline.status,
        cond = workspace_security.is_trusted,
        color = hurl_statusline.color,
      },
      {
        database_statusline.status,
        color = database_statusline.color,
      },
      {
        python_statusline.status,
        color = python_statusline.color,
      },
      {
        git_blame,
        color = "LualineGitBlame", -- Defined centrally in core/theme/highlights.lua
      },
    },
    lualine_y = { "progress" },
    lualine_z = { "location" },
  },
  winbar = {
    lualine_c = {
      {
        "filename",
        path = 1, -- Relative path
        separator = "", -- No separator needed in winbar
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
python_statusline.setup()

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
