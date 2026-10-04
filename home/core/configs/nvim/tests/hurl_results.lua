local results = require("plugins.hurl.results")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local source_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(source_buf, "/tmp/test_source.hurl")

-- Test 1: Display result creates a buffer
local entry1 = results.display({
  source_buf = source_buf,
  source_path = "/tmp/test_source.hurl",
  source_line = 1,
  stdout = '{"status":"ok"}',
  stderr = "< HTTP/2 200\n< content-type: application/json\n",
  exit_code = 0,
  duration_ms = 45.2,
  title = "Health Check",
})

check(entry1 ~= nil, "entry should be created")
check(vim.api.nvim_buf_is_valid(entry1.bufnr), "result buffer should be valid")
check(vim.bo[entry1.bufnr].filetype == "hurl_result", "filetype should be hurl_result")
check(vim.api.nvim_buf_get_name(entry1.bufnr):find("hurl%-result://", 1) ~= nil, "buffer name should follow hurl-result scheme")

-- Test 2: Views and Formatting
local lines_all = vim.api.nvim_buf_get_lines(entry1.bufnr, 0, -1, false)
check(#lines_all > 0, "result buffer should have content")
check(#entry1.body >= 3, "minified JSON should be formatted with indentation across multiple lines")

-- Test 2b: Highlight and view switching
local lines_body = entry1.body
check(lines_body[1]:match("^{"), "first line of body should be opening brace")

-- Test 3: Second entry and cycling
local entry2 = results.display({
  source_buf = source_buf,
  source_path = "/tmp/test_source.hurl",
  source_line = 10,
  stdout = '{"users":[]}',
  stderr = "< HTTP/2 200\n",
  exit_code = 0,
  duration_ms = 80.0,
  title = "Get Users",
})

check(entry2.counter == 2, "second entry should have counter 2")

-- Test 4: ensure_editor_window
local ed_win = results.ensure_editor_window()
check(ed_win ~= nil and vim.api.nvim_win_is_valid(ed_win), "ensure_editor_window should find valid window")

-- Test 5: Delete and clear
results.delete_entry(entry1)
results.clear_results(source_buf)

pcall(vim.api.nvim_buf_delete, source_buf, { force = true })

-- Test 6: Memory cap / history pruning
vim.g.HurlMaxResultsHistory = 3
local cap_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(cap_buf, "/tmp/cap_test.hurl")

local e_first = results.display({ source_buf = cap_buf, source_path = "/tmp/cap_test.hurl", stdout = "1", stderr = "" })
local first_buf = e_first.bufnr
check(vim.api.nvim_buf_is_valid(first_buf), "first buffer should initially be valid")

results.display({ source_buf = cap_buf, source_path = "/tmp/cap_test.hurl", stdout = "2", stderr = "" })
results.display({ source_buf = cap_buf, source_path = "/tmp/cap_test.hurl", stdout = "3", stderr = "" })
results.display({ source_buf = cap_buf, source_path = "/tmp/cap_test.hurl", stdout = "4", stderr = "" })

-- With max_history = 3, the 4th run should have pruned and deleted first_buf
check(not vim.api.nvim_buf_is_valid(first_buf), "oldest result buffer should be wiped when max_history is exceeded")

results.clear_results(cap_buf)
pcall(vim.api.nvim_buf_delete, cap_buf, { force = true })
vim.g.HurlMaxResultsHistory = nil

if #failures > 0 then
  error(("Hurl results test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl results test passed: %d assertions"):format(assertions))
