-- Verify process-local database result ownership and pane behavior.
local results = require("plugins.database.results")
local history = require("plugins.database.history")
local state = require("plugins.database.state")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_buf = vim.api.nvim_get_current_buf()
local sql_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(sql_buf, "/tmp/project/queries/report.sql")
vim.bo[sql_buf].filetype = "sql"
vim.api.nvim_set_current_buf(sql_buf)

results.set_user_closed(sql_buf, true)
check(results.is_user_closed(sql_buf), "Database user-closed state was not stored")
check(require("plugins.database.shared").user_closed_by_sql == state.user_closed_by_sql, "compatibility state changed")
results.set_user_closed(sql_buf, false)
check(not results.is_user_closed(sql_buf), "Database user-closed state was not cleared")

local first = results.create({
  source_buf = sql_buf,
  title = "select users",
  lines = { "id | name", "---+-----", "1  | Ada" },
  runtime = "0.125s",
  output_bytes = 42,
  filetype = "database_result",
  open = false,
})
local second = results.create({
  source_buf = sql_buf,
  title = "EXPLAIN",
  lines = { "QUERY PLAN", "Index Scan" },
  runtime = "0.250s",
  filetype = "database_explain",
  open = false,
})

for _, entry in ipairs({ first, second }) do
  local name = vim.api.nvim_buf_get_name(entry.bufnr)
  check(name:match("^database%-result://") ~= nil, "result buffers should use an internal URI")
  check(vim.bo[entry.bufnr].buftype == "nofile", "result buffers should not be backed by files")
  check(not vim.bo[entry.bufnr].buflisted, "result buffers should stay out of the ordinary buffer list")
  check(not vim.bo[entry.bufnr].modifiable and vim.bo[entry.bufnr].readonly, "managed results should be read-only")
  check(vim.fn.filereadable(name) == 0, "result URIs must not resolve to physical files")
  check(vim.b[entry.bufnr].sql_source_buf == sql_buf, "result buffers should retain their source buffer")
end

check(first.counter == 1 and second.counter == 2, "result counters should be monotonic per SQL source")
check(results.active_for_source(sql_buf) == second, "the newest result should become active")
check(#history.get_results(sql_buf) == 2, "in-memory history should contain both results")
check(vim.b[first.bufnr].db_runtime == "0.125s", "runtime metadata should be stored on the result buffer")
check(vim.b[first.bufnr].db_output_bytes == 42, "output-size metadata should be stored on the result buffer")
check(
  vim.deep_equal(vim.b[first.bufnr].original_lines, { "id | name", "---+-----", "1  | Ada" }),
  "untruncated result lines should remain available to cell actions"
)

local old_name = vim.api.nvim_buf_get_name(first.bufnr)
check(results.rename(first.bufnr, "active users"), "in-memory result rename should succeed")
check(first.title == "active users", "rename should update result metadata")
check(vim.api.nvim_buf_get_name(first.bufnr) ~= old_name, "rename should update the result URI")
check(vim.fn.filereadable(vim.api.nvim_buf_get_name(first.bufnr)) == 0, "rename should not create a file")

local source_win = vim.api.nvim_get_current_win()
local result_win = results.show(first)
check(vim.api.nvim_get_current_win() == source_win, "opening a result should preserve SQL source focus")
check(result_win and vim.api.nvim_win_is_valid(result_win), "opening a result should create a reusable pane")
check(
  result_win and vim.api.nvim_win_get_buf(result_win) == first.bufnr,
  "the result pane should display the requested in-memory buffer"
)
check(result_win and vim.wo[result_win].winfixbuf, "the result pane should protect its buffer ownership")

vim.api.nvim_set_current_win(result_win)
history.cycle(1)
check(vim.api.nvim_win_get_buf(result_win) == second.bufnr, "result history should cycle in the same pane")
check(results.active_for_source(sql_buf) == second, "cycling history should update the active result")
vim.api.nvim_set_current_win(source_win)

local other_sql_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(other_sql_buf, "/tmp/project/queries/no-results.sql")
vim.bo[other_sql_buf].filetype = "sql"
vim.api.nvim_set_current_buf(other_sql_buf)
check(
  vim.wait(500, function() return results.result_window() == nil end),
  "a source without history should hide the result pane"
)
check(not results.is_user_closed(sql_buf), "automatic pane synchronization must not count as a user close")

vim.api.nvim_set_current_buf(sql_buf)
check(
  vim.wait(500, function()
    local win = results.result_window()
    return win ~= nil and vim.api.nvim_win_get_buf(win) == second.bufnr
  end),
  "returning to a SQL source should restore its active result"
)
result_win = results.result_window()
vim.wo[result_win].winfixbuf = false
vim.api.nvim_win_close(result_win, true)
check(results.is_user_closed(sql_buf), "closing the result pane manually should suppress automatic restore")
results.set_user_closed(sql_buf, false)
vim.api.nvim_buf_delete(other_sql_buf, { force = true })

local replacement = results.remove(second.bufnr)
check(replacement == first, "deleting the latest result should select its predecessor")
check(results.entry(second.bufnr) == nil, "deleted results should leave the buffer index")
vim.api.nvim_buf_delete(second.bufnr, { force = true })

local owner = results.owner_for_buffer(sql_buf)
check(owner and #owner.entries == 1, "owner history should shrink after deletion")
check(results.clear(owner) == 1, "clear should report the number of removed in-memory results")
check(#history.get_results(sql_buf) == 0, "clear should empty in-memory history")
check(not vim.api.nvim_buf_is_valid(first.bufnr), "clear should wipe result buffers")

local request_one = results.reserve(sql_buf, vim.api.nvim_buf_get_name(sql_buf))
local request_two = results.reserve(sql_buf, vim.api.nvim_buf_get_name(sql_buf))
local request_three = results.reserve(sql_buf, vim.api.nvim_buf_get_name(sql_buf))
local out_of_order_two = results.create({
  source_buf = sql_buf,
  title = "second request",
  lines = { "second" },
  request = request_two,
  open = false,
})
check(
  results.active_for_source(sql_buf) == nil,
  "an earlier completed request should wait while a later request is pending"
)
local out_of_order_three = results.create({
  source_buf = sql_buf,
  title = "third request",
  lines = { "third" },
  request = request_three,
  open = false,
})
local out_of_order_one = results.create({
  source_buf = sql_buf,
  title = "first request",
  lines = { "first" },
  request = request_one,
  open = false,
})
local ordered = history.get_results(sql_buf)
check(
  ordered[1] == out_of_order_one and ordered[2] == out_of_order_two and ordered[3] == out_of_order_three,
  "concurrent results should retain launch order instead of completion order"
)
check(
  results.active_for_source(sql_buf) == out_of_order_three,
  "a late older result must not replace the latest requested result"
)
results.clear(results.owner_for_buffer(sql_buf))

local successful_request = results.reserve(sql_buf, vim.api.nvim_buf_get_name(sql_buf))
local failed_later_request = results.reserve(sql_buf, vim.api.nvim_buf_get_name(sql_buf))
local successful_entry = results.create({
  source_buf = sql_buf,
  title = "successful request",
  lines = { "success" },
  request = successful_request,
  open = false,
})
check(results.active_for_source(sql_buf) == nil, "a pending later request should defer result activation")
results.release(failed_later_request, { open = false })
check(
  results.active_for_source(sql_buf) == successful_entry,
  "failure of the latest request should promote the newest successful result"
)
results.clear(results.owner_for_buffer(sql_buf))

local original_system = vim.system
local captured_stdin
vim.system = function(_, opts, callback)
  captured_stdin = opts.stdin
  callback({
    code = 0,
    stdout = "id | name\n---+-----\n2  | Grace\n",
    stderr = "",
  })
  return { kill = function() end }
end
vim.api.nvim_buf_set_lines(sql_buf, 0, -1, false, { "SELECT 1;", "SELECT 2;" })
vim.b[sql_buf].db = "postgresql://localhost/test"
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd("normal! Vj")
local visual_ok, visual_error = pcall(require("plugins.database.query").run_visual_selection)
check(visual_ok, "visual SQL execution should use the custom runner: " .. tostring(visual_error))
check(captured_stdin == "SELECT 1;\nSELECT 2;", "visual execution should pass only the selected SQL to stdin")
check(
  vim.wait(500, function() return #history.get_results(sql_buf) == 1 end),
  "visual execution should register history"
)
local visual_entry = history.get_results(sql_buf)[1]
check(
  visual_entry and vim.bo[visual_entry.bufnr].buftype == "nofile",
  "visual execution should also create an in-memory result"
)

local query_ok, query_error = pcall(
  require("plugins.database.query").run_query_async,
  "postgresql://localhost/test",
  "SELECT * FROM users;",
  sql_buf,
  "select_users"
)
vim.system = original_system
check(query_ok, "custom query execution should create an in-memory result: " .. tostring(query_error))
check(vim.wait(500, function() return #history.get_results(sql_buf) == 2 end), "query callback should register history")
local query_entry = history.get_results(sql_buf)[2]
check(query_entry and vim.bo[query_entry.bufnr].buftype == "nofile", "query output should be a nofile buffer")
check(
  query_entry and vim.api.nvim_buf_get_name(query_entry.bufnr):match("^database%-result://"),
  "query output should never receive a filesystem path"
)
if query_entry then
  local query_owner = query_entry.owner
  local result_win = results.result_window()
  if result_win then
    vim.wo[result_win].winfixbuf = false
    vim.api.nvim_win_close(result_win, true)
  end
  results.clear(query_owner)
end

vim.api.nvim_set_current_buf(original_buf)
vim.api.nvim_buf_delete(sql_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Database in-memory state test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Database in-memory state test passed: %d assertions"):format(assertions))
