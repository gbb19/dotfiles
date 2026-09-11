local buffers = require("plugins.snacks.buffers")._test

local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local root = vim.fs.normalize(vim.fn.getcwd())
local items = {
  { git_file = vim.fs.joinpath(root, "modified.lua") },
  { git_file = vim.fs.joinpath(root, "clean.lua") },
  { git_file = vim.fs.joinpath(vim.fs.dirname(root), "outside.lua") },
  { git_file = nil },
}
buffers.apply_git_status(items, root, { ["modified.lua"] = " M" })
check(items[1].status == " M", "buffer status should match a workspace-relative Git path")
check(items[2].status == nil, "clean buffers should not receive a Git status")
check(items[3].status == nil, "buffers outside the workspace should not receive a Git status")
check(items[4].status == nil, "unnamed buffers should not receive a Git status")

local original_filename = Snacks.picker.format.filename
local original_git_status = Snacks.picker.format.git_status
Snacks.picker.format.filename = function() return { { "file" } } end
Snacks.picker.format.git_status = function(item) return { { item.status } } end

local function rendered(item)
  return table.concat(vim.tbl_map(function(chunk) return chunk[1] end, buffers.format_buffer(item, {})))
end

check(
  rendered({ is_pinned = true, modified = true, status = " M" }) == "[P] [+]  M",
  "formatter should show pinned, unsaved, and Git indicators together"
)
check(
  rendered({ is_pinned = false, modified = false }) == "           file",
  "formatter should reserve stable columns when a buffer is clean"
)

Snacks.picker.format.filename = original_filename
Snacks.picker.format.git_status = original_git_status

if #failures > 0 then
  io.stderr:write(
    ("Snacks buffer status test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Snacks buffer status test passed: %d assertions"):format(assertions))
