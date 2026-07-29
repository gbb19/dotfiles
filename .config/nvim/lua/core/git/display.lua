local M = {}

local function take_width(text, width, from_end)
  local chars = vim.fn.strchars(text)
  local best = ""
  for count = 1, chars do
    local start = from_end and (chars - count) or 0
    local part = vim.fn.strcharpart(text, start, count)
    if vim.fn.strdisplaywidth(part) > width then break end
    best = part
  end
  return best
end

---Keep both ends of a Git label while bounding its display width.
---@param text string
---@param max_width? integer
---@return string
function M.compact(text, max_width)
  max_width = math.max(1, max_width or 40)
  if vim.fn.strdisplaywidth(text) <= max_width then return text end
  if max_width == 1 then return "…" end

  local available = max_width - 1
  local left_width = math.ceil(available * 0.55)
  local right_width = available - left_width
  return take_width(text, left_width, false) .. "…" .. take_width(text, right_width, true)
end

return M
