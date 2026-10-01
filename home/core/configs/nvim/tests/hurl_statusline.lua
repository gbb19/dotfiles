local statusline = require("plugins.hurl.statusline")
local env_mod = require("plugins.hurl.environment")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

-- Test 1: Non-hurl buffer
local normal_buf = vim.api.nvim_create_buf(false, true)
vim.bo[normal_buf].filetype = "lua"
vim.api.nvim_set_current_buf(normal_buf)
check(statusline.status() == "", "status should be empty for non-hurl buffer")
check(statusline.environment() == nil, "environment should be nil for non-hurl buffer")

-- Test 2: Hurl buffer without environment
local hurl_buf = vim.api.nvim_create_buf(false, true)
vim.bo[hurl_buf].filetype = "hurl"
vim.api.nvim_set_current_buf(hurl_buf)
check(statusline.status():find("HURL", 1, true) ~= nil, "status should include HURL")

-- Test 3: Hurl buffer with environment
env_mod.set(hurl_buf, "staging")
check(statusline.status() == "HURL staging", "status should show HURL staging")
check(statusline.color() == "DiagnosticInfo", "staging should use DiagnosticInfo")

-- Test 4: Production environment color
env_mod.set(hurl_buf, "production")
check(statusline.status() == "HURL production", "status should show HURL production")
check(statusline.color() == "DiagnosticError", "production should use DiagnosticError")

-- Test 5: Result buffer
local result_buf = vim.api.nvim_create_buf(false, true)
vim.bo[result_buf].filetype = "hurl_result"
vim.api.nvim_set_current_buf(result_buf)
check(statusline.status():find("HURL", 1, true) ~= nil, "result buffer should report HURL")

-- Cleanup
pcall(vim.api.nvim_buf_delete, normal_buf, { force = true })
pcall(vim.api.nvim_buf_delete, hurl_buf, { force = true })
pcall(vim.api.nvim_buf_delete, result_buf, { force = true })

if #failures > 0 then
  error(("Hurl statusline test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl statusline test passed: %d assertions"):format(assertions))
