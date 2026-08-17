-- Add onedark theme using built-in vim.pack
vim.pack.add({
  "https://github.com/navarasu/onedark.nvim",
})

-- Centralized color palette for the default onedark theme
local colors = {
  bg0 = "#20242A",        -- Editor background
  bg1 = "#262A31",        -- Floating windows & Panel background
  bg_d = "#20242A",       -- Statusline & Terminal background
  bg2 = "#2B303A",        -- Cursor line background
  bg_select = "#2c384e",  -- Selected item background (dark slate blue)
  bg_search = "#473c29",  -- Inactive search highlight background (dark gold)
  hint    = "#7A8FA8",   -- Hint fg: distinctly blue-toned, darker than regular text (#ABB2BF)
  bg_hint = "#2A303A",    -- Hint bg: slightly lighter than bg1 for subtle distinction
  border  = "#3B4048",    -- Shared border for panels, splits, and sticky context
  fg     = "#ABB2BF",     -- Default editor foreground
  muted  = "#5C6370",     -- Secondary text and inactive UI
  white  = "#FFFFFF",     -- Emphasis text on selected items
  indent = "#353B45",     -- Subtle indentation guides

  -- Syntax colors: Zed One Dark base, saturation +20% (hue & lightness unchanged)
  red    = "#D9686E",     -- property, variable.parameter  (base: #D07277)
  orange = "#C79561",     -- number, boolean, string.regex  (base: #BF956A)
  yellow = "#E8C47A",     -- constant, selector             (base: #DFC184)
  green  = "#A1C77A",     -- string, text.literal           (base: #A1C181)
  cyan   = "#65B9C7",     -- type, enum, operator           (base: #6EB4BF)
  blue   = "#68ACF3",     -- function, constructor, label   (base: #74ADE8)
  purple = "#B76ED7",     -- keyword, preproc               (base: #B477CF)
}

local highlights = {
  -- 1. Shared UI borders
  UiBorder = { fg = colors.border },
  WinSeparator = { fg = colors.border, bg = colors.bg0 },

  -- 2. Floating Windows
  NormalFloat = { bg = colors.bg1 },
  FloatBorder = { fg = colors.border, bg = colors.bg1 },
  BlinkCmpMenuBorder = { fg = colors.border, bg = colors.bg1 },
  BlinkCmpDocBorder = { fg = colors.border, bg = colors.bg1 },
  BlinkCmpSignatureHelpBorder = { fg = colors.border, bg = colors.bg1 },

  -- 3. Underlines for Diagnostics (Curly error lens underlines)
  DiagnosticUnderlineError = { fmt = "undercurl", sp = colors.red },
  DiagnosticUnderlineWarn  = { fmt = "undercurl", sp = colors.orange },
  DiagnosticUnderlineInfo  = { fmt = "undercurl", sp = colors.blue },
  DiagnosticUnderlineHint  = { fmt = "undercurl", sp = colors.muted },

  -- 4. Snacks Indent Lines
  SnacksIndent = { fg = colors.indent },
  SnacksIndentScope = { fg = colors.muted },

  -- 5. Snacks Input, Picker, and Dashboard
  SnacksInputBorder = { fg = colors.border },
  SnacksPickerBorder = { fg = colors.border },
  SnacksPickerListCursorLine = { bg = colors.bg2, fg = colors.white, bold = true },
  SnacksPickerMatch = { bg = colors.bg_search, fg = colors.yellow, fmt = "none" },
  SnacksPickerSearch = { bg = colors.bg_search, fg = colors.yellow, bold = true },
  SnacksPickerPreviewCursorLine = { bg = colors.bg2 },
  SnacksPickerGitCommit = { fg = colors.yellow },
  SnacksPickerGitDate = { fg = colors.purple },
  SnacksPickerGitAuthor = { fg = colors.green },
  SnacksPickerGitBranch = { fg = colors.cyan },
  SnacksPickerGitBranchCurrent = { fg = colors.blue, bold = true },
  SnacksPickerGitAhead = { fg = colors.yellow, bold = true },
  SnacksPickerGitBehind = { fg = colors.cyan, bold = true },
  SnacksPickerGitGone = { fg = colors.red },
  SnacksPickerGitStatusAdded = { fg = colors.green },
  SnacksPickerGitStatusModified = { fg = colors.orange },
  SnacksPickerGitStatusDeleted = { fg = colors.red },
  SnacksDashboardFileName = { fg = colors.cyan },
  SnacksDashboardPath = { fg = colors.muted },

  -- 6. Bufferline and tab strip
  TabLine = { fg = colors.muted, bg = colors.bg1 },
  TabLineFill = { fg = colors.muted, bg = colors.bg1 },
  TabLineSel = { fg = colors.fg, bg = colors.bg0, bold = true },
  BufferLineFill = { fg = colors.muted, bg = colors.bg1 },
  BufferLineBackground = { fg = colors.muted, bg = colors.bg1 },
  BufferLineBufferSelected = { fg = colors.fg, bg = colors.bg0, bold = true },
  BufferLineTab = { fg = colors.muted, bg = colors.bg1 },
  BufferLineTabSelected = { fg = colors.fg, bg = colors.bg0, bold = true },
  BufferLineSeparator = { fg = colors.border, bg = colors.bg1 },
  BufferLineSeparatorSelected = { fg = colors.border, bg = colors.bg0 },

  -- 7. Lualine and winbar custom components
  LualineGitBlame = { fg = colors.muted },
  WinbarPath = { fg = colors.muted, bg = colors.bg0 },

  -- 8. LSP Inlay Hints
  LspInlayHint = { fg = colors.hint, bg = colors.bg_hint },

  -- 9. Native Buffer Search (/ and ?)
  Search = { bg = colors.bg_search, fg = colors.yellow, bold = true },
  CurSearch = { bg = colors.yellow, fg = colors.bg0, bold = true },
  IncSearch = { bg = colors.yellow, fg = colors.bg0, bold = true },

  -- 10. Treesitter Context (continuous with the editor background)
  TreesitterContext           = { bg = colors.bg0 },
  TreesitterContextLineNumber = { bg = colors.bg0, fg = colors.border },
  TreesitterContextBottom     = { bg = colors.bg0, underline = true, sp = colors.border },
  TreesitterContextSeparator  = { bg = colors.bg0, fg = colors.border },
}

-- Load onedark with configuration
local ok, onedark = pcall(require, "onedark")
if not ok then return end

onedark.setup({
  style = "dark",
  transparent = false,
  term_colors = true,
  colors = colors,
  highlights = highlights,
})

vim.cmd("colorscheme onedark")

return {
  colors = colors,
  highlights = highlights,
}
