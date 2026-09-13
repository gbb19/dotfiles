local M = {}

---@class ThemePalette
---@field bg string
---@field panel string
---@field fg string
---@field muted string
---@field border string
---@field indent string
---@field selected_bg string
---@field selected_fg string
---@field search_bg string
---@field search_fg string
---@field hint string
---@field hint_bg string
---@field red string
---@field orange string
---@field yellow string
---@field green string
---@field cyan string
---@field blue string
---@field purple string

---@param foreground string
---@param background string
---@param amount number
---@return string
function M.blend(foreground, background, amount)
  local channels = {}
  for index = 2, 6, 2 do
    local fg = tonumber(foreground:sub(index, index + 1), 16)
    local bg = tonumber(background:sub(index, index + 1), 16)
    channels[#channels + 1] = math.floor(fg * amount + bg * (1 - amount) + 0.5)
  end
  return ("#%02x%02x%02x"):format(unpack(channels))
end

local function luminance(color)
  local values = {}
  for index = 2, 6, 2 do
    local value = tonumber(color:sub(index, index + 1), 16) / 255
    values[#values + 1] = value <= 0.04045 and value / 12.92 or ((value + 0.055) / 1.055) ^ 2.4
  end
  return values[1] * 0.2126 + values[2] * 0.7152 + values[3] * 0.0722
end

function M.contrast(first, second)
  local a, b = luminance(first), luminance(second)
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
end

---Keep the theme's foreground when readable; otherwise use the better extreme.
function M.readable(fg, bg)
  if M.contrast(fg, bg) >= 4.5 then return fg end
  return M.contrast("#000000", bg) > M.contrast("#ffffff", bg) and "#000000" or "#ffffff"
end

---@param group string
---@param attribute string
---@param fallback string
---@return string
function M.color(group, attribute, fallback)
  local hl = vim.api.nvim_get_hl(0, { name = group, link = false, create = false })
  if hl.reverse then attribute = attribute == "bg" and "fg" or "bg" end
  local value = hl[attribute]
  return type(value) == "number" and ("#%06x"):format(value) or fallback
end

---Only read native groups that our UI overlay does not overwrite. In particular,
---NormalFloat/Search/TabLine may still contain a previous theme's custom colors.
---@return ThemePalette
function M.generic()
  local dark = vim.o.background == "dark"
  local bg = M.color("Normal", "bg", dark and "#000000" or "#ffffff")
  local fg = M.color("Normal", "fg", dark and "#ffffff" or "#000000")
  local blue = M.color("Function", "fg", fg)
  local yellow = M.color("DiagnosticWarn", "fg", fg)
  local selected = M.color("Visual", "bg", M.blend(fg, bg, 0.16))
  local search_bg = M.blend(yellow, bg, 0.16)
  return {
    bg = bg,
    panel = M.blend(fg, bg, 0.035),
    fg = fg,
    muted = M.color("Comment", "fg", M.blend(fg, bg, 0.55)),
    border = M.blend(fg, bg, 0.25),
    indent = M.blend(fg, bg, 0.13),
    selected_bg = selected,
    selected_fg = M.readable(M.color("Visual", "fg", fg), selected),
    search_bg = search_bg,
    search_fg = M.readable(yellow, search_bg),
    hint = M.color("DiagnosticHint", "fg", blue),
    hint_bg = M.blend(fg, bg, 0.06),
    red = M.color("DiagnosticError", "fg", fg),
    orange = M.color("Number", "fg", yellow),
    yellow = yellow,
    green = M.color("String", "fg", fg),
    cyan = M.color("Type", "fg", blue),
    blue = blue,
    purple = M.color("Keyword", "fg", fg),
  }
end

return M
