-- Add lualine.nvim using built-in vim.pack
vim.pack.add({
  "https://github.com/nvim-lualine/lualine.nvim",
})

local kulala_statusline = require("plugins.kulala.statusline")
local database_statusline = require("plugins.database.statusline")
local worktree_statusline = require("plugins.lualine.worktree")
local workspace_security = require("core.workspace_security")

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
    theme = "onedark",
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
        "branch",
        icon = "",
        cond = workspace_security.is_trusted,
        fmt = function(branch) return worktree_statusline.compact_branch(branch) end,
      },
      {
        worktree_statusline.status,
        icon = "󰉋",
        color = "LualineWorktree",
        cond = workspace_security.is_trusted,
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
        color = { gui = "bold" },
      },
      {
        database_statusline.runtime,
        color = "LualineGitBlame", -- Soft, subtle dimmed gray (reused from theme.lua)
      },
    },
  },
  inactive_winbar = {
    lualine_c = {
      {
        "filename",
        path = 1,
        color = "LualineGitBlame", -- Reuse dimmed gray defined in theme.lua
      },
      {
        database_statusline.runtime,
        color = "LualineGitBlame",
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
