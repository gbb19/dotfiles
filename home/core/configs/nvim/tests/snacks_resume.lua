local resume = require("plugins.snacks.resume")
local picker = resume.open("files_test", Snacks.picker.files, { cwd = vim.uv.cwd() })

local found = vim.wait(
  5000,
  function() return picker.finder and picker.finder.items and #picker.finder.items > 0 end,
  50
)
if not found then
  io.stderr:write("Snacks files finder timed out\n")
  vim.cmd("cquit 1")
end

local item_count = #picker.finder.items
local expected_cursor = math.min(2, item_count)
picker.list.cursor = expected_cursor
picker.list.top = 1
picker:close()

local state = resume.state.files_test
if not state or not state.items or #state.items ~= item_count then
  io.stderr:write("Snacks files picker did not preserve cached items\n")
  vim.cmd("cquit 1")
end

local resumed = resume.resume("files_test")
if not resumed or resumed.closed or #resumed.finder.items ~= item_count then
  io.stderr:write("Snacks files picker did not resume from cached items\n")
  vim.cmd("cquit 1")
end

local restored = vim.wait(5000, function() return resumed.closed or resumed.list.cursor == expected_cursor end, 50)
if not restored or resumed.closed or resumed.list.cursor ~= expected_cursor then
  io.stderr:write("Snacks files picker did not restore its cursor\n")
  vim.cmd("cquit 1")
end

resumed:close()
resume.state.files = { marker = "files" }
resume.state.grep = { marker = "grep" }
resume.state.keep = { marker = "keep" }
resume.clear({ "files", "grep" })
if resume.has("files") or resume.has("grep") or not resume.has("keep") then
  io.stderr:write("Snacks resume did not selectively clear stale file search state\n")
  vim.cmd("cquit 1")
end
resume.clear()
if resume.has("files_test") or resume.has("keep") then
  io.stderr:write("Snacks resume did not clear all picker state\n")
  vim.cmd("cquit 1")
end

print(("Snacks resume integration passed: %d cached items"):format(item_count))
