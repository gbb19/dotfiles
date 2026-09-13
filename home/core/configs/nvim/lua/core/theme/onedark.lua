-- Preserve this configuration's customized OneDark syntax and palette.
local colors = {
  bg0 = "#20242A", -- Editor background
  bg1 = "#262A31", -- Floating windows & Panel background
  bg_d = "#20242A", -- Statusline & Terminal background
  bg2 = "#2B303A", -- Cursor line background
  bg_select = "#2c384e", -- Selected item background (dark slate blue)
  bg_search = "#473c29", -- Inactive search highlight background (dark gold)
  hint = "#7A8FA8", -- Hint fg: distinctly blue-toned, darker than regular text (#ABB2BF)
  bg_hint = "#2A303A", -- Hint bg: slightly lighter than bg1 for subtle distinction
  border = "#3B4048", -- Shared border for panels, splits, and sticky context
  fg = "#ABB2BF", -- Default editor foreground
  muted = "#5C6370", -- Secondary text and inactive UI
  white = "#FFFFFF", -- Emphasis text on selected items
  indent = "#353B45", -- Subtle indentation guides

  -- Syntax colors: Zed One Dark base, saturation +20% (hue & lightness unchanged)
  red = "#D9686E", -- property, variable.parameter  (base: #D07277)
  orange = "#C79561", -- number, boolean, string.regex  (base: #BF956A)
  yellow = "#E8C47A", -- constant, selector             (base: #DFC184)
  green = "#A1C77A", -- string, text.literal           (base: #A1C181)
  cyan = "#65B9C7", -- type, enum, operator           (base: #6EB4BF)
  blue = "#68ACF3", -- function, constructor, label   (base: #74ADE8)
  purple = "#B76ED7", -- keyword, preproc               (base: #B477CF)
}
local M = {}
function M.setup()
  local onedark = require("onedark")
  onedark.setup({ style = "dark", transparent = false, term_colors = true, colors = colors })
end

function M.palette()
  return {
    bg = colors.bg0,
    panel = colors.bg1,
    fg = colors.fg,
    muted = colors.muted,
    border = colors.border,
    indent = colors.indent,
    selected_bg = colors.bg2,
    selected_fg = colors.white,
    search_bg = colors.bg_search,
    search_fg = colors.yellow,
    hint = colors.hint,
    hint_bg = colors.bg_hint,
    red = colors.red,
    orange = colors.orange,
    yellow = colors.yellow,
    green = colors.green,
    cyan = colors.cyan,
    blue = colors.blue,
    purple = colors.purple,
  }
end
return M
