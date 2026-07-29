-- Add onedark theme using built-in vim.pack
vim.pack.add({
  "https://github.com/navarasu/onedark.nvim",
})

-- Centralized color palette for the default onedark theme
local onedark_colors = {
  bg0 = "#20242A",        -- Editor background
  bg1 = "#262A31",        -- Floating windows & Panel background
  bg_d = "#20242A",       -- Statusline & Terminal background
  bg2 = "#2B303A",        -- Cursor line background
  bg_select = "#2c384e",  -- Selected item background (dark slate blue)
  bg_search = "#473c29",  -- Inactive search highlight background (dark gold)
  hint    = "#7A8FA8",   -- Hint fg: distinctly blue-toned, darker than regular text (#ABB2BF)
  bg_hint = "#2A303A",    -- Hint bg: slightly lighter than bg1 for subtle distinction
  border  = "#3B4048",    -- Shared border for panels, splits, and sticky context

  -- Syntax colors: Zed One Dark base, saturation +20% (hue & lightness unchanged)
  red    = "#D9686E",     -- property, variable.parameter  (base: #D07277)
  orange = "#C79561",     -- number, boolean, string.regex  (base: #BF956A)
  yellow = "#E8C47A",     -- constant, selector             (base: #DFC184)
  green  = "#A1C77A",     -- string, text.literal           (base: #A1C181)
  cyan   = "#65B9C7",     -- type, enum, operator           (base: #6EB4BF)
  blue   = "#68ACF3",     -- function, constructor, label   (base: #74ADE8)
  purple = "#B76ED7",     -- keyword, preproc               (base: #B477CF)
}

local onedark_highlights = {
  -- 1. Shared UI borders
  UiBorder = { fg = onedark_colors.border },
  WinSeparator = { fg = onedark_colors.border, bg = onedark_colors.bg0 },

  -- 2. Floating Windows
  NormalFloat = { bg = onedark_colors.bg1 },
  FloatBorder = { fg = onedark_colors.border, bg = onedark_colors.bg1 },
  BlinkCmpMenuBorder = { fg = onedark_colors.border, bg = onedark_colors.bg1 },
  BlinkCmpDocBorder = { fg = onedark_colors.border, bg = onedark_colors.bg1 },
  BlinkCmpSignatureHelpBorder = { fg = onedark_colors.border, bg = onedark_colors.bg1 },

  -- 3. Underlines for Diagnostics (Curly error lens underlines)
  DiagnosticUnderlineError = { fmt = "undercurl", sp = "$red" },
  DiagnosticUnderlineWarn  = { fmt = "undercurl", sp = "$orange" },
  DiagnosticUnderlineInfo  = { fmt = "undercurl", sp = "$blue" },
  DiagnosticUnderlineHint  = { fmt = "undercurl", sp = "$grey" },

  -- 4. Snacks Indent Lines
  SnacksIndent = { fg = "#353b45" },
  SnacksIndentScope = { fg = "#5c6370" },

  -- 5. Snacks Input and Picker
  SnacksInputBorder = { fg = onedark_colors.border },
  SnacksPickerBorder = { fg = onedark_colors.border },
  SnacksPickerListCursorLine = { bg = onedark_colors.bg_select, fg = "#ffffff", bold = true },
  SnacksPickerMatch = { fg = "$blue", bold = true },
  SnacksPickerSearch = { bg = onedark_colors.bg_search, fg = "$yellow", bold = true },
  SnacksPickerPreviewCursorLine = { bg = onedark_colors.bg2 },
  SnacksPickerGitCommit = { fg = "$yellow" },
  SnacksPickerGitDate = { fg = "$purple" },
  SnacksPickerGitAuthor = { fg = "$green" },
  SnacksPickerGitBranch = { fg = "$cyan" },
  SnacksPickerGitBranchCurrent = { fg = "$blue", bold = true },
  SnacksPickerGitAhead = { fg = "$yellow", bold = true },
  SnacksPickerGitBehind = { fg = "$cyan", bold = true },
  SnacksPickerGitGone = { fg = "$red" },
  SnacksPickerGitStatusAdded = { fg = "$green" },
  SnacksPickerGitStatusModified = { fg = "$orange" },
  SnacksPickerGitStatusDeleted = { fg = "$red" },

  -- 6. Lualine and winbar custom components
  LualineGitBlame = { fg = "#5c6370" },
  LualineWorktree = { fg = onedark_colors.cyan, bold = true },
  WinbarPath = { fg = "$grey", bg = onedark_colors.bg0 },

  -- 7. LSP Inlay Hints
  LspInlayHint = { fg = onedark_colors.hint, bg = onedark_colors.bg_hint },

  -- 8. Native Buffer Search (/ and ?)
  Search = { bg = onedark_colors.bg_search, fg = "$yellow", bold = true },
  CurSearch = { bg = "$yellow", fg = onedark_colors.bg0, bold = true },
  IncSearch = { bg = "$yellow", fg = onedark_colors.bg0, bold = true },

  -- 9. Treesitter Context (continuous with the editor background)
  TreesitterContext           = { bg = onedark_colors.bg0 },
  TreesitterContextLineNumber = { bg = onedark_colors.bg0, fg = onedark_colors.border },
  TreesitterContextBottom     = { bg = onedark_colors.bg0, underline = true, sp = onedark_colors.border },
  TreesitterContextSeparator  = { bg = onedark_colors.bg0, fg = onedark_colors.border },
}

-- Load onedark with configuration
local ok, onedark = pcall(require, "onedark")
if not ok then return end

onedark.setup({
  style = "dark",
  transparent = false,
  term_colors = true,
  colors = onedark_colors,
  highlights = onedark_highlights,
})

vim.cmd("colorscheme onedark")
