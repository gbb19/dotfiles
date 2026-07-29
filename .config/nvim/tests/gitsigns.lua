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

print(("Gitsigns tests passed: %d assertions"):format(assertions))
