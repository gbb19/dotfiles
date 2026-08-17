local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function normal_map(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == lhs then return map end
  end
end

local function open_float(enter)
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, enter, {
    relative = "editor",
    row = 1,
    col = 1,
    width = 20,
    height = 1,
    style = "minimal",
  })
  return buf, win
end

local esc = normal_map("<Esc>")
check(esc and type(esc.callback) == "function", "normal-mode Esc should use the hover-aware callback")
check(esc and esc.desc == "Close Hover / Clear Search Highlight", "Esc should describe both close behaviors")

local hover = require("core.hover")
local source_win = vim.api.nvim_get_current_win()
local source_buf = vim.api.nvim_get_current_buf()
local responsive_opts = hover.options()
check(
  responsive_opts.max_width == math.min(80, math.max(1, vim.o.columns - 4)),
  "K hover should share the blame popup's responsive 80-column cap"
)
check(
  responsive_opts.max_height == math.max(1, vim.o.lines - vim.o.cmdheight - 4),
  "K hover should cap its dynamic height at the available editor space"
)

local unrelated_buf, unrelated_win = open_float(false)
esc.callback()
check(vim.api.nvim_win_is_valid(unrelated_win), "Esc should not close unrelated floating windows")
vim.api.nvim_win_close(unrelated_win, true)
if vim.api.nvim_buf_is_valid(unrelated_buf) then vim.api.nvim_buf_delete(unrelated_buf, { force = true }) end

local cleanup_called = false
local _, custom_win = open_float(false)
hover.register(custom_win, {
  source_win = source_win,
  source_buf = source_buf,
  close = function() cleanup_called = true end,
})
esc.callback()
check(cleanup_called, "Esc should run registered hover cleanup")
check(not vim.api.nvim_win_is_valid(custom_win), "Esc should close a registered hover from its source")

local _, wrapped_win = open_float(false)
hover.register(wrapped_win, { source_win = source_win, source_buf = source_buf })
check(hover.constrain(wrapped_win, 12), "registered K hover should support responsive constraints")
check(vim.api.nvim_win_get_width(wrapped_win) == 12, "K hover width should shrink to its responsive cap")
check(
  vim.wo[wrapped_win].wrap and vim.wo[wrapped_win].linebreak and vim.wo[wrapped_win].breakindent,
  "K hover should wrap at word boundaries like the blame popup"
)
hover.close(wrapped_win)

local _, native_win = open_float(false)
vim.api.nvim_win_set_var(native_win, "textDocument/hover", source_buf)
esc.callback()
check(not vim.api.nvim_win_is_valid(native_win), "Esc should close a native LSP hover from its source")

local _, blame_win = open_float(false)
vim.api.nvim_win_set_var(blame_win, "gitsigns_preview", "blame")
esc.callback()
check(not vim.api.nvim_win_is_valid(blame_win), "Esc should close the Gitsigns blame popup")

local _, focused_win = open_float(true)
hover.register(focused_win, { source_win = source_win, source_buf = source_buf })
esc.callback()
check(not vim.api.nvim_win_is_valid(focused_win), "Esc should close a focused hover")
check(vim.api.nvim_get_current_win() == source_win, "closing a focused hover should restore its source window")

vim.api.nvim_buf_set_lines(source_buf, 0, -1, false, { "hover-search-target" })
vim.api.nvim_win_set_cursor(source_win, { 1, 0 })
vim.o.hlsearch = true
vim.cmd("silent /hover-search-target")
check(vim.v.hlsearch == 1, "test setup should enable search highlighting")
esc.callback()
check(vim.v.hlsearch == 0, "Esc should still clear search highlighting when no hover is open")
vim.bo[source_buf].modified = false

if #failures > 0 then
  error(table.concat(failures, "\n"))
end

print(("Hover tests passed: %d assertions"):format(assertions))
