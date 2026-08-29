local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_inspect = package.loaded["plugins.kulala.inspect"]
local original_upstream = package.loaded["plugins.kulala.upstream"]
local source_buf = vim.api.nvim_get_current_buf()
local source_win = vim.api.nvim_get_current_win()
local inspect_calls = 0

local function inspection_buffer()
  local bufnr = vim.fn.bufnr("kulala://inspect")
  return bufnr >= 0 and vim.api.nvim_buf_is_valid(bufnr) and bufnr or nil
end

local function close_inspection(expected_buf)
  local bufnr = inspection_buffer()
  if not bufnr or (expected_buf and expected_buf ~= bufnr) then return false end
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  return true
end

package.loaded["plugins.kulala.upstream"] = {
  close_inspection = close_inspection,
  inspect_request_lines = function(bufnr)
    inspect_calls = inspect_calls + 1
    check(bufnr == source_buf, "inspect should resolve the request from its source buffer")
    return {
      "GET https://example.test/users",
      "Authorization: Bearer <resolved>",
    }
  end,
  inspection_buffer = inspection_buffer,
}
package.loaded["plugins.kulala.inspect"] = nil
local inspect = require("plugins.kulala.inspect")

inspect.toggle()
local first_buf = inspection_buffer()
local first_win = first_buf and vim.fn.win_findbuf(first_buf)[1]
check(inspect_calls == 1, "inspect should resolve the current request")
check(first_buf ~= nil, "inspect preview should own a scratch buffer")
check(vim.api.nvim_get_current_win() == source_win, "inspect preview must not steal focus from its source")
check(
  first_win and vim.api.nvim_win_get_config(first_win).focusable == false,
  "inspect preview window should be non-focusable"
)
check(inspect._test.timeout == 15000, "inspect preview should have a bounded display timeout")

inspect.toggle()
check(inspect_calls == 1, "invoking inspect while visible should close the existing preview")
check(inspection_buffer() == nil, "toggle-close should remove the inspection buffer")

inspect.toggle()
local moving_buf = inspection_buffer()
vim.api.nvim_exec_autocmds("CursorMoved", { buf = source_buf })
check(
  vim.wait(500, function() return not vim.api.nvim_buf_is_valid(moving_buf) end),
  "moving in the source buffer should close the non-focusable preview"
)

inspect.toggle()
local timed_buf = inspection_buffer()
inspect._test.close(timed_buf)
check(not vim.api.nvim_buf_is_valid(timed_buf), "the timeout callback should close only its own preview")

close_inspection()
package.loaded["plugins.kulala.inspect"] = original_inspect
package.loaded["plugins.kulala.upstream"] = original_upstream

if #failures > 0 then
  io.stderr:write(
    ("Kulala inspect lifecycle test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Kulala inspect lifecycle test passed: %d assertions"):format(assertions))
