local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

vim.cmd.packadd("gitsigns.nvim")

local stale_blame = require("plugins.gitsigns.stale_blame")
check(stale_blame.install(), "stale-blame guard should install against the bundled Gitsigns API")
check(stale_blame.install(), "stale-blame guard installation should be idempotent")

local CacheEntry = require("gitsigns.cache").CacheEntry
local stale_entry = setmetatable({
  git_obj = { relpath = nil },
  blame_valid = function() error("stale entry should return before running blame") end,
}, { __index = CacheEntry })
local stale_ok, stale_result = pcall(stale_entry.get_blame, stale_entry, 1, {})
check(stale_ok and stale_result == nil, "missing checkout paths should produce no blame instead of asserting")

local deleted_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_delete(deleted_buf, { force = true })
local deleted_entry = setmetatable({
  bufnr = deleted_buf,
  git_obj = { relpath = "tracked.lua" },
  blame_valid = function() error("deleted entries should return before running blame") end,
}, { __index = CacheEntry })
local deleted_ok, deleted_result = pcall(deleted_entry.get_blame, deleted_entry, 1, {})
check(
  deleted_ok and deleted_result == nil,
  "a blame callback queued before workspace attach should ignore its deleted buffer"
)

local racing_buf = vim.api.nvim_create_buf(false, true)
local racing_entry = setmetatable({
  bufnr = racing_buf,
  git_obj = { relpath = "tracked.lua" },
  blame_valid = function(self)
    vim.api.nvim_buf_delete(self.bufnr, { force = true })
    return vim.bo[self.bufnr].buftype == ""
  end,
}, { __index = CacheEntry })
local racing_ok, racing_result = pcall(racing_entry.get_blame, racing_entry, 1, {})
check(
  racing_ok and racing_result == nil,
  "a buffer deleted during an in-flight blame should be treated as stale"
)

local transitioning_entry = setmetatable({
  git_obj = { relpath = "tracked.lua" },
  blame_valid = function(self)
    self.git_obj.relpath = nil
    error("assertion failed!")
  end,
}, { __index = CacheEntry })
local transition_ok, transition_result =
  pcall(transitioning_entry.get_blame, transitioning_entry, 1, {})
check(
  transition_ok and transition_result == nil,
  "a path invalidated during an in-flight blame should be treated as stale"
)

local valid_entry = setmetatable({
  git_obj = { relpath = "tracked.lua" },
  blame_valid = function() error("sentinel blame failure") end,
}, { __index = CacheEntry })
local valid_ok, valid_error = pcall(valid_entry.get_blame, valid_entry, 1, {})
check(not valid_ok, "the stale-context guard must not hide unrelated blame failures")
check(
  tostring(valid_error):find("sentinel blame failure", 1, true) ~= nil,
  "unrelated blame failures should retain their original error"
)

local blame_preview = require("plugins.gitsigns.blame_preview")
check(blame_preview.install(), "blame-preview constraints should install")
check(blame_preview.install(), "blame-preview constraint installation should be idempotent")

local preview_buf = vim.api.nvim_create_buf(false, true)
local preview_win = vim.api.nvim_open_win(preview_buf, false, {
  relative = "editor",
  row = 1,
  col = 1,
  width = 60,
  height = 2,
  style = "minimal",
})
vim.w[preview_win].gitsigns_preview = "blame"
check(
  blame_preview._test.constrain(preview_win, 30),
  "line-blame popup should be recognized and constrained"
)
check(vim.api.nvim_win_get_width(preview_win) == 30, "line-blame popup should respect its maximum width")
check(vim.wo[preview_win].wrap, "line-blame popup should wrap long lines")
check(vim.wo[preview_win].linebreak, "line-blame popup should wrap at word boundaries")
check(vim.wo[preview_win].breakindent, "wrapped blame lines should retain indentation")
vim.api.nvim_win_close(preview_win, true)

print(("Gitsigns tests passed: %d assertions"):format(assertions))
