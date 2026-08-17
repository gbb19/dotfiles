local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local dependencies = {
  "kulala.api",
  "kulala.ui",
  "kulala.ui.markdown",
}
local originals = {}
for _, name in ipairs(dependencies) do originals[name] = package.loaded[name] end

local after_request
local upstream_close_count = 0
local upstream_win
package.loaded["kulala.api"] = {
  on = function(event, callback)
    check(event == "after_request", "result manager should subscribe to the public after_request event")
    after_request = callback
  end,
}
package.loaded["kulala.ui"] = {
  close_kulala_buffer = function()
    upstream_close_count = upstream_close_count + 1
    if upstream_win and vim.api.nvim_win_is_valid(upstream_win) then
      vim.api.nvim_win_close(upstream_win, true)
    end
    upstream_win = nil
  end,
}
package.loaded["kulala.ui.markdown"] = {
  format_body_view = function(body) return "### Response body\n```json\n" .. body .. "\n```" end,
  format_headers_view = function() return "### Response headers" end,
  format_headers_body_view = function(_, body) return "### All\n" .. body end,
  format_script_output = function() return "### Script output" end,
  format_stats_table = function() return "| Stat | Value |" end,
}

package.loaded["plugins.kulala.results"] = nil
local results = require("plugins.kulala.results")
results.setup()
check(type(after_request) == "function", "result manager should register its response callback")

local source_a = vim.api.nvim_create_buf(true, false)
local source_b = vim.api.nvim_create_buf(true, false)
local source_c = vim.api.nvim_create_buf(true, false)
local source_d = vim.api.nvim_create_buf(true, false)
local source_e = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(source_a, "/tmp/kulala-a.http")
vim.api.nvim_buf_set_name(source_b, "/tmp/kulala-b.http")
vim.api.nvim_buf_set_name(source_c, "/tmp/kulala-c.http")
vim.api.nvim_buf_set_name(source_d, "/tmp/kulala-d.http")
vim.api.nvim_buf_set_name(source_e, "/tmp/kulala-e.http")
vim.bo[source_a].filetype = "http"
vim.bo[source_b].filetype = "http"
vim.bo[source_c].filetype = "http"
vim.bo[source_d].filetype = "http"
vim.bo[source_e].filetype = "http"
vim.api.nvim_set_current_buf(source_a)

local function response(bufnr, name, code, body, request_file)
  return {
    buf = bufnr,
    buf_name = vim.api.nvim_buf_get_name(bufnr),
    file = request_file or vim.api.nvim_buf_get_name(bufnr),
    line = 3,
    method = "graphql",
    name = name,
    response_code = code,
    duration = 25e6,
    body = body,
    headers = "",
    headers_tbl = {},
    stats = {},
  }
end

local a1 = results.capture(response(source_a, "First Query", 200, '{"first":true}'), { open = false })
local a2 = results.capture(response(source_a, "Second Query", 201, '{"second":true}'), { open = false })
local b1 = results.capture(
  response(source_b, "Other Query", 200, '{"other":true}', "/tmp/included-request.http"),
  { open = false }
)

check(a1 and a2 and b1, "responses should create result entries")
check(a1.owner == a2.owner, "responses from one HTTP buffer should share one history")
check(a1.owner ~= b1.owner, "different HTTP buffers should have isolated histories")
check(
  b1.owner.source_path == vim.api.nvim_buf_get_name(source_b),
  "the sending buffer should own a response even when its parsed request comes from another file"
)
check(#a1.owner.results == 2, "source A should retain both response history entries")
check(#b1.owner.results == 1, "source B should retain only its own response history")
check(not vim.bo[a1.bufnr].buflisted, "result buffers should stay out of the normal file-buffer list")
check(vim.bo[a1.bufnr].buftype == "nofile", "result buffers should not write response data to disk")
check(vim.bo[a1.bufnr].filetype == "kulala_result", "result buffers should have a dedicated filetype")
check(
  vim.api.nvim_buf_get_name(a1.bufnr):find("001-First-Query", 1, true) ~= nil,
  "result buffer names should include the history counter and request name"
)
local a2_text = table.concat(vim.api.nvim_buf_get_lines(a2.bufnr, 0, -1, false), "\n")
check(a2_text:find("History: `2/2`", 1, true) ~= nil, "result summary should show source-local history position")
check(a2_text:find('{"second":true}', 1, true) ~= nil, "result buffer should render its response body")

results._test.show_entry(a2, false)
local result_win = vim.fn.win_findbuf(a2.bufnr)[1]
check(result_win ~= nil, "opening a result should create a reusable result pane")
vim.api.nvim_set_current_win(result_win)
local changed_result = pcall(vim.cmd, "buffer " .. source_b)
check(not changed_result, "winfixbuf should reject replacing a result pane with a normal buffer")
check(vim.api.nvim_win_get_buf(result_win) == a2.bufnr, "a rejected buffer switch should preserve the current result")

vim.wo[result_win].winfixbuf = false
vim.api.nvim_exec_autocmds("BufWinEnter", { buffer = a2.bufnr })
check(vim.wo[result_win].winfixbuf, "result lifecycle events should restore winfixbuf protection")
vim.api.nvim_set_current_win(vim.fn.win_findbuf(source_a)[1])

vim.wo[result_win].winfixbuf = false
vim.api.nvim_win_set_buf(result_win, source_b)
vim.wait(100, function() return vim.api.nvim_win_get_buf(result_win) == a2.bufnr end)
check(
  vim.api.nvim_win_get_buf(result_win) == a2.bufnr,
  "the pane owner should restore a result replaced through the window API"
)
check(vim.wo[result_win].winfixbuf, "restoring an API-replaced result should re-enable winfixbuf")

local normal_buffer = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(normal_buffer)
vim.api.nvim_set_current_win(result_win)
results.jump_to_source()
check(
  vim.api.nvim_get_current_buf() == source_a,
  "jumping to source should intentionally release a result pane when no source window exists"
)
check(not vim.wo.winfixbuf, "an intentionally released result pane should become a normal editor window")
results._test.show_entry(a2, false)
result_win = vim.fn.win_findbuf(a2.bufnr)[1]

for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
  if win ~= result_win and vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
end
vim.api.nvim_set_current_win(result_win)
local routed_editor = results.ensure_editor_window()
vim.wait(100)
check(
  routed_editor and vim.api.nvim_win_is_valid(routed_editor)
    and vim.api.nvim_win_get_buf(routed_editor) == source_a,
  "routing from an isolated result should create a source editor pane"
)
local result_window_count = 0
for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
  local bufnr = vim.api.nvim_win_get_buf(win)
  if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "kulala_result" then
    result_window_count = result_window_count + 1
  end
end
check(result_window_count == 1, "creating an editor pane must not duplicate the result split")
check(
  vim.api.nvim_win_get_buf(result_win) == a2.bufnr and vim.wo[result_win].winfixbuf,
  "editor routing should preserve the original locked result pane"
)

vim.api.nvim_set_current_buf(source_b)
vim.wait(100, function() return result_win and vim.api.nvim_win_get_buf(result_win) == b1.bufnr end)
check(
  result_win and vim.api.nvim_win_get_buf(result_win) == b1.bufnr,
  ("entering another HTTP buffer should show only that source's active result (got %s, expected %s)"):format(
    tostring(result_win and vim.api.nvim_win_get_buf(result_win)),
    ("%s, owner %s"):format(
      tostring(b1.bufnr),
      tostring(results._test.pane_buffers[result_win])
    )
  )
)

vim.api.nvim_set_current_buf(source_a)
vim.wait(100, function() return result_win and vim.api.nvim_win_get_buf(result_win) == a2.bufnr end)
check(
  result_win and vim.api.nvim_win_get_buf(result_win) == a2.bufnr,
  "returning to an HTTP buffer should restore its own active result"
)

vim.api.nvim_set_current_buf(source_c)
vim.wait(100, function() return not vim.api.nvim_win_is_valid(result_win) end)
check(
  not vim.api.nvim_win_is_valid(result_win),
  "an HTTP buffer without history should close the result pane"
)

vim.api.nvim_set_current_buf(source_a)
vim.wait(100, function() return vim.fn.win_findbuf(a2.bufnr)[1] ~= nil end)
result_win = vim.fn.win_findbuf(a2.bufnr)[1]
check(
  result_win ~= nil and vim.api.nvim_win_is_valid(result_win),
  "returning to a source with history should restore its result pane"
)
result_window_count = 0
for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
  local bufnr = vim.api.nvim_win_get_buf(win)
  if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "kulala_result" then
    result_window_count = result_window_count + 1
  end
end
check(result_window_count == 1, "restoring a source result must create exactly one result pane")
check(vim.wo[result_win].winfixbuf, "a restored result pane should immediately re-enable winfixbuf")
check(
  results._test.released_panes[result_win] == nil,
  "a restored result pane must not inherit a stale intentional-release marker"
)
local replaced_restored = pcall(vim.api.nvim_win_set_buf, result_win, source_b)
check(
  not replaced_restored and vim.api.nvim_win_get_buf(result_win) == a2.bufnr,
  "winfixbuf should prevent changing buffers inside a restored result pane"
)
vim.wo[result_win].winfixbuf = false
vim.api.nvim_win_set_buf(result_win, source_b)
vim.wait(100, function()
  return vim.api.nvim_win_is_valid(result_win)
    and vim.api.nvim_win_get_buf(result_win) == a2.bufnr
    and vim.wo[result_win].winfixbuf
end)
check(
  vim.api.nvim_win_get_buf(result_win) == a2.bufnr and vim.wo[result_win].winfixbuf,
  "the ownership guard should restore a buffer changed through the window API"
)

vim.api.nvim_set_current_win(result_win)
results.cycle(-1)
check(vim.api.nvim_get_current_buf() == a1.bufnr, "[b should switch within the current source history")
local history_popup
for _, win in ipairs(vim.api.nvim_list_wins()) do
  local config = vim.api.nvim_win_get_config(win)
  if config.relative == "editor" then
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    if table.concat(lines, "\n"):find("➔ [1] First Query", 1, true) then
      history_popup = win
      break
    end
  end
end
check(history_popup ~= nil, "[b should show the current source history in a popup")
check(
  history_popup and not vim.bo[vim.api.nvim_win_get_buf(history_popup)].buflisted,
  "the history popup should stay out of normal buffers"
)

local source_win = vim.fn.win_findbuf(source_a)[1]
vim.api.nvim_set_current_win(source_win)
vim.api.nvim_set_current_buf(source_b)
vim.wait(100, function() return vim.api.nvim_win_get_buf(result_win) == b1.bufnr end)
check(
  history_popup and not vim.api.nvim_win_is_valid(history_popup),
  "switching HTTP sources should close a stale history popup"
)
vim.api.nvim_set_current_buf(source_a)
vim.wait(100, function() return vim.api.nvim_win_get_buf(result_win) == a1.bufnr end)
check(
  vim.api.nvim_win_get_buf(result_win) == a1.bufnr,
  "each HTTP buffer should remember its independently selected active result"
)

vim.api.nvim_set_current_win(result_win)
results.cycle(-1)
check(vim.api.nvim_get_current_buf() == a2.bufnr, "history cycling should wrap")
local second_popup
for _, win in ipairs(vim.api.nvim_list_wins()) do
  local config = vim.api.nvim_win_get_config(win)
  if config.relative == "editor" then second_popup = win end
end
check(second_popup ~= nil, "]b should replace the popup for the newly active result")

local original_input = vim.ui.input
vim.ui.input = function(_, callback) callback("Renamed Result") end
results.rename_current()
vim.ui.input = original_input
check(a2.title == "Renamed Result", "result history entries should support user-defined names")
check(
  vim.api.nvim_buf_get_name(a2.bufnr):find("002-Renamed-Result", 1, true) ~= nil,
  "renaming should update the visible result buffer name"
)

results.delete_current()
check(not vim.api.nvim_buf_is_valid(a2.bufnr), "deleting a result should wipe its buffer")
check(#a1.owner.results == 1 and a1.owner.results[1] == a1, "deleting should update only its source history")
check(#b1.owner.results == 1, "deleting source A history must not affect source B")

results.ensure_editor_window()
vim.api.nvim_set_current_buf(source_b)
results.sync_source(source_b)
after_request({ response = response(source_b, "Scheduled Query", 202, '{"scheduled":true}') })
vim.wait(100, function() return #b1.owner.results == 2 end)
check(#b1.owner.results == 2, "public after_request events should append to the matching source history")
check(upstream_close_count > 0, "opening a managed result should close the transient upstream UI")

local scheduled = b1.owner.results[2]
local scheduled_win = vim.fn.win_findbuf(scheduled.bufnr)[1]
check(
  scheduled_win and vim.wo[scheduled_win].winfixbuf,
  "the reusable result window should stay isolated with winfixbuf"
)
vim.api.nvim_set_current_win(scheduled_win)
vim.cmd("bdelete")
check(not vim.api.nvim_buf_is_loaded(scheduled.bufnr), ":bd should unload the current result buffer")
check(not vim.bo[scheduled.bufnr].buflisted, ":bd should remove the result from the buffer list")
check(results._test.entries_by_buf[scheduled.bufnr] == nil, ":bd should remove the result from managed history")
check(#b1.owner.results == 1 and b1.owner.results[1] == b1, ":bd should preserve sibling history entries")

if vim.bo.filetype == "kulala_result" then results.ensure_editor_window() end
vim.api.nvim_set_current_buf(source_e)
results.sync_source(source_e)

local transient_d_buf = vim.api.nvim_create_buf(false, true)
vim.bo[transient_d_buf].filetype = "kulala_ui"
upstream_win = vim.api.nvim_open_win(transient_d_buf, false, {
  split = "right",
  win = vim.api.nvim_get_current_win(),
})
local transient_d_win = upstream_win
local close_count_before_late_d = upstream_close_count
local late_d_response = response(
  source_e,
  "Late D",
  200,
  '{"source":"d"}',
  vim.api.nvim_buf_get_name(source_d)
)
late_d_response._kulala_source_buf = source_d
late_d_response._kulala_source_path = vim.api.nvim_buf_get_name(source_d)
local late_d = results.capture(late_d_response)
check(
  late_d.owner.source_buf == source_d
    and late_d.owner.source_path == vim.fs.normalize(vim.api.nvim_buf_get_name(source_d)),
  "a late response should retain the source captured when request D started even if response.buf points to E"
)
check(
  vim.fn.win_findbuf(late_d.bufnr)[1] == nil,
  "a late response from D must not appear while E is the active HTTP source"
)
check(
  upstream_close_count > close_count_before_late_d,
  "an inactive source completion should close Kulala's transient upstream response UI"
)
check(
  not vim.api.nvim_win_is_valid(transient_d_win),
  "an inactive source completion should remove the actual transient upstream result split"
)

local response_e = response(source_e, "Current E", 201, '{"source":"e"}')
response_e._kulala_source_buf = source_e
response_e._kulala_source_path = vim.api.nvim_buf_get_name(source_e)
local current_e = results.capture(response_e)
local race_result_win = vim.fn.win_findbuf(current_e.bufnr)[1]
check(
  race_result_win ~= nil and vim.api.nvim_win_get_buf(race_result_win) == current_e.bufnr,
  "E's own response should appear in the result pane while E is active"
)

local second_late_d_response = response(
  source_e,
  "Later D",
  202,
  '{"source":"d-again"}',
  vim.api.nvim_buf_get_name(source_d)
)
second_late_d_response._kulala_source_buf = source_d
second_late_d_response._kulala_source_path = vim.api.nvim_buf_get_name(source_d)
local second_transient_buf = vim.api.nvim_create_buf(false, true)
vim.bo[second_transient_buf].filetype = "kulala_ui"
upstream_win = vim.api.nvim_open_win(second_transient_buf, false, {
  split = "right",
  win = race_result_win,
})
local second_transient_win = upstream_win
local second_late_d = results.capture(second_late_d_response)
check(
  vim.fn.win_findbuf(second_late_d.bufnr)[1] == nil,
  "another late D response should remain hidden while E is active"
)
check(
  not vim.api.nvim_win_is_valid(second_transient_win),
  "late D's transient split should close when E already has a managed result"
)
check(
  vim.api.nvim_win_is_valid(race_result_win)
    and vim.api.nvim_win_get_buf(race_result_win) == current_e.bufnr,
  "closing late D's upstream UI should reassert E's existing managed result"
)

vim.api.nvim_set_current_buf(source_d)
vim.wait(100, function() return vim.fn.win_findbuf(second_late_d.bufnr)[1] ~= nil end)
check(
  vim.fn.win_findbuf(second_late_d.bufnr)[1] ~= nil,
  "switching back to D should show D's latest previously completed response"
)

results.clear_buffer_results(source_a)
check(results._test.owners[a1.owner.key] == nil, "clearing buffer results should remove all history for source A")

for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
  if results._test.entries_by_buf[bufnr] and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
end
for _, bufnr in ipairs({ source_a, source_b, source_c, source_d, source_e, normal_buffer }) do
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end
for _, name in ipairs(dependencies) do package.loaded[name] = originals[name] end
results._test.close_history_popup()
package.loaded["plugins.kulala.results"] = nil

if #failures > 0 then
  io.stderr:write(("Kulala result manager test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala result manager test passed: %d assertions"):format(assertions))
