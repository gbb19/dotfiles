local M = {}

---@param c ThemePalette
---@return table<string, vim.api.keyset.highlight>
function M.build(c)
  return {
    -- 1. Shared UI borders
    UiBorder = { fg = c.border },
    WinSeparator = { fg = c.border, bg = c.bg },

    -- 2. Floating Windows
    NormalFloat = { bg = c.panel, fg = c.fg },
    BlinkCmpMenu = { bg = c.panel, fg = c.fg },
    BlinkCmpDoc = { bg = c.panel, fg = c.fg },
    BlinkCmpSignatureHelp = { bg = c.panel, fg = c.fg },
    FloatBorder = { fg = c.border, bg = c.panel },
    BlinkCmpMenuBorder = { fg = c.border, bg = c.panel },
    BlinkCmpDocBorder = { fg = c.border, bg = c.panel },
    BlinkCmpSignatureHelpBorder = { fg = c.border, bg = c.panel },

    -- 3. Underlines for Diagnostics (Curly error lens underlines)
    DiagnosticUnderlineError = { undercurl = true, cterm = { underline = true }, sp = c.red },
    DiagnosticUnderlineWarn = { undercurl = true, cterm = { underline = true }, sp = c.orange },
    DiagnosticUnderlineInfo = { undercurl = true, cterm = { underline = true }, sp = c.blue },
    DiagnosticUnderlineHint = { undercurl = true, cterm = { underline = true }, sp = c.muted },

    -- 4. Snacks Indent Lines
    SnacksIndent = { fg = c.indent },
    SnacksIndentScope = { fg = c.muted },

    -- 5. Snacks Input, Picker, and Dashboard
    SnacksInputBorder = { fg = c.border },
    SnacksPickerBorder = { fg = c.border },
    -- Picker/input surfaces originally use Normal, unlike completion/doc floats.
    SnacksInputNormal = { bg = c.bg, fg = c.fg },
    SnacksInputTitle = { fg = c.blue },
    SnacksPicker = { bg = c.bg, fg = c.fg },
    SnacksPickerInput = { link = "SnacksPicker" },
    SnacksPickerList = { link = "SnacksPicker" },
    SnacksPickerPreview = { link = "SnacksPicker" },
    SnacksPickerBox = { link = "SnacksPicker" },
    SnacksPickerInputBorder = { link = "SnacksPickerBorder" },
    SnacksPickerListBorder = { link = "SnacksPickerBorder" },
    SnacksPickerPreviewBorder = { link = "SnacksPickerBorder" },
    SnacksPickerBoxBorder = { link = "SnacksPickerBorder" },
    SnacksPickerTitle = { fg = c.red },
    SnacksPickerInputTitle = { link = "SnacksPickerTitle" },
    SnacksPickerListTitle = { link = "SnacksPickerTitle" },
    SnacksPickerPreviewTitle = { link = "SnacksPickerTitle" },
    SnacksPickerBoxTitle = { link = "SnacksPickerTitle" },
    SnacksPickerListCursorLine = { bg = c.selected_bg, fg = c.selected_fg },
    SnacksPickerMatch = { bg = c.search_bg, fg = c.search_fg },
    SnacksPickerSearch = { bg = c.search_bg, fg = c.search_fg },
    SnacksPickerPreviewCursorLine = { bg = c.selected_bg },
    SnacksPickerGitCommit = { fg = c.yellow },
    SnacksPickerGitDate = { fg = c.purple },
    SnacksPickerGitAuthor = { fg = c.green },
    SnacksPickerGitBranch = { fg = c.cyan },
    SnacksPickerGitBranchCurrent = { fg = c.blue },
    SnacksPickerGitAhead = { fg = c.yellow },
    SnacksPickerGitBehind = { fg = c.cyan },
    SnacksPickerGitGone = { fg = c.red },
    SnacksPickerGitStatusAdded = { fg = c.green },
    SnacksPickerGitStatusModified = { fg = c.orange },
    SnacksPickerGitStatusDeleted = { fg = c.red },
    SnacksDashboardFileName = { fg = c.cyan },
    SnacksDashboardPath = { fg = c.muted },

    -- 6. Bufferline and tab strip
    TabLine = { fg = c.muted, bg = c.panel },
    TabLineFill = { fg = c.muted, bg = c.panel },
    TabLineSel = { fg = c.fg, bg = c.bg },
    BufferLineFill = { fg = c.muted, bg = c.panel },
    BufferLineBackground = { fg = c.muted, bg = c.panel },
    BufferLineBufferSelected = { fg = c.fg, bg = c.bg, bold = true },
    BufferLineTab = { fg = c.muted, bg = c.panel },
    BufferLineTabSelected = { fg = c.fg, bg = c.bg, bold = true },
    BufferLineSeparator = { fg = c.border, bg = c.panel },
    BufferLineSeparatorSelected = { fg = c.border, bg = c.bg, bold = true },

    -- 7. Lualine and winbar custom components
    LualineGitBlame = { fg = c.muted },
    WinbarPath = { fg = c.muted, bg = c.bg },

    -- 8. LSP Inlay Hints
    LspInlayHint = { fg = c.hint, bg = c.hint_bg },

    -- 9. Native Buffer Search (/ and ?)
    Search = { bg = c.search_bg, fg = c.search_fg, ctermfg = 0, ctermbg = 11 },
    CurSearch = { bg = c.yellow, fg = c.bg, ctermfg = 0, ctermbg = 11 },
    IncSearch = { bg = c.yellow, fg = c.bg },

    -- 10. Treesitter Context (continuous with the editor background)
    TreesitterContext = { bg = c.bg },
    TreesitterContextLineNumber = { bg = c.bg, fg = c.border },
    TreesitterContextBottom = { bg = c.bg, sp = c.border },
    TreesitterContextSeparator = { bg = c.bg, fg = c.border },
  }
end

return M
