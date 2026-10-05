local M = {}
local configured = {}
local tokyo_colors
local palette = require("core.theme.palette")

M.names = {
  "onedark",
  "tokyonight-night",
  "tokyonight-storm",
  "tokyonight-moon",
  "tokyonight-day",
  "catppuccin-latte",
  "catppuccin-frappe",
  "catppuccin-macchiato",
  "catppuccin-mocha",
}

function M.canonical(name)
  if name == "tokyonight" then return "tokyonight-moon" end
  if name == "catppuccin" or name == "catppuccin-nvim" then return "catppuccin-mocha" end
  -- The 2026 provider publishes names that differ from its colorscheme files.
  if name == "code-2026-dark" then return "dark-2026" end
  if name == "code-2026-light" then return "light-2026" end
  return name
end

function M.background(name)
  name = M.canonical(name)
  if name == "tokyonight-day" or name == "catppuccin-latte" then return "light" end
  if vim.tbl_contains(M.names, name) then return "dark" end
end

---Called at ColorSchemePre, including for native :colorscheme invocations.
function M.configure(name)
  name = M.canonical(name)
  if not vim.tbl_contains(M.names, name) then return end
  local family = name:match("^[^-]+")
  if configured[family] then return end
  if family == "onedark" then
    require("core.theme.onedark").setup()
  elseif family == "tokyonight" then
    require("tokyonight").setup({
      style = "moon",
      transparent = false,
      terminal_colors = true,
      plugins = { all = true, auto = false },
      on_colors = function(colors) tokyo_colors = vim.deepcopy(colors) end,
    })
  elseif family == "catppuccin" then
    require("catppuccin").setup({ transparent_background = false, term_colors = true, auto_integrations = true })
  end
  configured[family] = true
end

---@return ThemePalette
function M.resolve(name)
  if name == "onedark" then return require("core.theme.onedark").palette() end
  if vim.tbl_contains(M.names, name) and name:match("^tokyonight%-") and tokyo_colors then
    local c = tokyo_colors
    local search = palette.blend(c.yellow, c.bg, 0.16)
    return {
      bg = c.bg,
      panel = c.bg_dark,
      fg = c.fg,
      muted = c.comment,
      border = palette.blend(c.fg, c.bg, 0.23),
      indent = c.fg_gutter,
      selected_bg = c.bg_highlight,
      selected_fg = palette.readable(c.fg, c.bg_highlight),
      search_bg = search,
      search_fg = palette.readable(c.yellow, search),
      hint = c.hint,
      hint_bg = palette.blend(c.fg, c.bg, 0.06),
      red = c.red,
      orange = c.orange,
      yellow = c.yellow,
      green = c.green,
      cyan = c.cyan,
      blue = c.blue,
      purple = c.magenta,
    }
  end
  if vim.tbl_contains(M.names, name) and name:match("^catppuccin%-") then
    local flavour = name:match("^catppuccin%-(.+)$")
    local c = require("catppuccin.palettes").get_palette(flavour)
    local search = palette.blend(c.yellow, c.base, 0.16)
    return {
      bg = c.base,
      panel = c.mantle,
      fg = c.text,
      muted = c.overlay1,
      border = c.surface2,
      indent = c.surface0,
      selected_bg = c.surface1,
      selected_fg = palette.readable(c.text, c.surface1),
      search_bg = search,
      search_fg = palette.readable(c.yellow, search),
      hint = c.teal,
      hint_bg = c.surface0,
      red = c.red,
      orange = c.peach,
      yellow = c.yellow,
      green = c.green,
      cyan = c.sky,
      blue = c.blue,
      purple = c.mauve,
    }
  end
  local c = palette.generic()
  -- dark-2026 publishes code-2026-dark as its native colorscheme name.
  if name == "dark-2026" or name == "code-2026-dark" then
    c.hint = "#969696" -- Match the gray sampled from VS Code.
    c.hint_bg = "#151E22"
  end
  return c
end

return M
