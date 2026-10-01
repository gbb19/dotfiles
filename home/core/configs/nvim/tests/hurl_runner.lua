local runner = require("plugins.hurl.runner")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "# Get Users List",
  "GET https://api.example.com/users",
  "HTTP 200",
  "",
  "# Create New User",
  "POST https://api.example.com/users",
  "{",
  '  "name": "Alice"',
  "}",
  "HTTP 201",
  "",
  "GET https://api.example.com/users/1",
  "HTTP 200",
})

-- Test 1: First entry detection
local idx1, title1, line1 = runner.detect_entry(buf, 2)
check(idx1 == 1, ("entry 1 should have index 1, got %d"):format(idx1))
check(title1 == "Get Users List", ("entry 1 title should be 'Get Users List', got %s"):format(title1))
check(line1 == 2, ("entry 1 line should be 2, got %d"):format(line1))

-- Test 2: Second entry detection
local idx2, title2, line2 = runner.detect_entry(buf, 7)
check(idx2 == 2, ("entry 2 should have index 2, got %d"):format(idx2))
check(title2 == "Create New User", ("entry 2 title should be 'Create New User', got %s"):format(title2))
check(line2 == 6, ("entry 2 line should be 6, got %d"):format(line2))

-- Test 3: Third entry detection (no comment, falls back to method/url)
local idx3, title3, line3 = runner.detect_entry(buf, 12)
check(idx3 == 3, ("entry 3 should have index 3, got %d"):format(idx3))
check(title3:find("GET", 1, true) ~= nil, ("entry 3 title should contain GET, got %s"):format(title3))

vim.api.nvim_buf_delete(buf, { force = true })

if #failures > 0 then
  error(("Hurl runner test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl runner test passed: %d assertions"):format(assertions))
