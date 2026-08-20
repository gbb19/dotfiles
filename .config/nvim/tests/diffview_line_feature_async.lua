local actions = require("plugins.diffview.actions")
local git_feature = require("core.git.feature")
local git_repo = require("core.git.repo")
local notify = require("core.notify")

local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_context_async = git_repo.context_async
local original_resolve_async = git_feature.resolve_line_commit_async
local original_open_command = actions.open_command
local original_highlights = package.loaded["plugins.diffview.review_highlights"]
local original_notify = notify.notify
notify.notify = function() end

local context_requests = {}
git_repo.context_async = function(cwd, callback)
  local request = { cwd = cwd, callback = callback, cancelled = false }
  context_requests[#context_requests + 1] = request
  return function() request.cancelled = true end
end

local feature_requests = {}
git_feature.resolve_line_commit_async = function(file, line, cwd, callback)
  local request = { file = file, line = line, cwd = cwd, callback = callback, cancelled = false }
  feature_requests[#feature_requests + 1] = request
  return function() request.cancelled = true end
end

package.loaded["plugins.diffview.review_highlights"] = { start = function() end }

local opened_command
actions.open_command = function(command)
  opened_command = command
  return {}
end

actions.open_line_feature_diff()
check(#context_requests == 0, "unnamed buffers should keep the immediate validation path")

local temp_root = vim.fn.tempname()
local file = vim.fs.joinpath(temp_root, "source.txt")
vim.fn.mkdir(temp_root, "p")
vim.fn.writefile({ "return true" }, file)
local bufnr = vim.fn.bufadd(file)
vim.fn.bufload(bufnr)
file = vim.api.nvim_buf_get_name(bufnr)
vim.api.nvim_set_current_buf(bufnr)
vim.api.nvim_win_set_cursor(0, { 1, 0 })

actions.open_line_feature_diff()
check(#context_requests == 1 and #feature_requests == 0, "line feature action should resolve repository context first")
context_requests[1].callback({ root = "/repo" })
check(
  #feature_requests == 1
    and feature_requests[1].file == file
    and feature_requests[1].line == 1
    and feature_requests[1].cwd == "/repo",
  "line feature action should pass captured file, line, and repository root"
)
vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "return false" })
feature_requests[1].callback({ commit = "abc12345", kind = "commit", detail = "abc12345" })
check(opened_command == nil, "changed buffers should suppress stale line feature results")

vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "return true" })
actions.open_line_feature_diff()
context_requests[2].callback({ root = "/repo" })
local cancelled_request = feature_requests[2]
actions.open_line_feature_diff()
check(cancelled_request.cancelled, "starting a new line feature action should cancel the previous feature search")

context_requests[3].callback({ root = "/repo" })
feature_requests[3].callback({ commit = "fedcba98", kind = "merge", detail = "fedcba98 (merged in main)" })
check(opened_command == "DiffviewOpen fedcba98^!", "current line feature results should open the requested Diffview")

actions.open_command = original_open_command
git_repo.context_async = original_context_async
git_feature.resolve_line_commit_async = original_resolve_async
package.loaded["plugins.diffview.review_highlights"] = original_highlights
notify.notify = original_notify
vim.bo[bufnr].modified = false

if #failures > 0 then
  io.stderr:write(
    ("Diffview line feature async test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Diffview line feature async test passed: %d assertions"):format(assertions))
