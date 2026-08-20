local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local test_root = vim.fn.tempname()
local project_root = test_root .. "/project"
vim.fn.mkdir(project_root .. "/requests", "p")

local dependency_names = {
  "kulala",
  "plugins.kulala.environment",
  "plugins.kulala.examples",
  "plugins.kulala.request_context",
  "plugins.kulala.upstream",
  "snacks",
}
local originals = {}
for _, name in ipairs(dependency_names) do
  originals[name] = package.loaded[name]
end

local after_request
local input_value
local overwrite_choice = "Cancel"
local picker_options
local started = {}
local delayed
local delay_bind = false

package.loaded["plugins.kulala.upstream"] = {
  config = function() return { kulala_core = { timeout = 1000 } } end,
  on_after_request = function(callback)
    after_request = callback
    return true
  end,
}
package.loaded["plugins.kulala.environment"] = {
  project_root = function() return project_root end,
  get = function() return "dev" end,
  with_active = function(bufnr, callback) vim.api.nvim_buf_call(bufnr, callback) end,
}
package.loaded["plugins.kulala.request_context"] = nil
package.loaded["plugins.kulala.examples"] = nil
local contexts = require("plugins.kulala.request_context")
local examples = require("plugins.kulala.examples")
examples._test.set_storage_root(project_root .. "/.kulala/examples")

package.loaded["kulala"] = {
  run = function()
    local bufnr = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1]:match("^###%s*(.+)$")
    local request = {
      file = vim.api.nvim_buf_get_name(bufnr),
      start_line = 1,
      method = "GRAPHQL",
      name = name,
    }
    local context = contexts.start(request, bufnr)
    if delay_bind then
      delayed = { context = context, request = request }
    else
      examples.bind(context, request)
    end
    started[#started + 1] = context
  end,
}

local original_input = vim.ui.input
local original_select = vim.ui.select
vim.ui.input = function(_, callback) callback(input_value) end
vim.ui.select = function(_, _, callback) callback(overwrite_choice) end

examples.setup()
check(type(after_request) == "function", "example manager should subscribe to after_request")

local function source(name, request_name)
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, project_root .. "/requests/" .. name .. ".http")
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    "### " .. request_name,
    "GRAPHQL {{URL}}",
    "",
    "query " .. request_name .. " { __typename }",
  })
  vim.bo[bufnr].filetype = "http"
  return bufnr
end

local function complete(context, body, code, content_type)
  local identity = context.identity
  local response = {
    file = identity.request_path,
    line = identity.line,
    method = "POST",
    name = identity.name,
    response_code = code or 200,
    body = body,
    headers = "X-Api-Key: should-never-be-persisted",
    headers_tbl = {
      ["Content-Type"] = content_type or "application/json",
      Authorization = "Bearer should-never-be-persisted",
    },
  }
  after_request({ response = response })
  return response
end

local source_a = source("a", "DailyActiveMachines")
local source_b = source("b", "DailySales")
vim.api.nvim_set_current_buf(source_a)
vim.api.nvim_win_set_cursor(0, { 2, 0 })

input_value = "normal dev"
examples.run_and_save(source_a)
check(#started == 1, "run-and-save should start the request exactly once")
complete(started[1], '{"machineCount":12}')

local items = examples.list(project_root)
local initial_item
for _, item in ipairs(items) do
  if item.metadata.name == "normal dev" then initial_item = item end
end
check(#items == 1, "a completed request should persist one response example")
check(
  initial_item and initial_item.metadata.name == "normal dev",
  "the persisted example should retain its display name"
)
check(
  initial_item and initial_item.metadata.request_name == "DailyActiveMachines",
  "the example should belong to its named block"
)
check(
  initial_item
    and initial_item.metadata_path:find(
        project_root .. "/.kulala/examples/requests/a.http/DailyActiveMachines/normal-dev/metadata.json",
        1,
        true
      )
      ~= nil,
  "repo examples should use source-file/request/example directory structure"
)
check(
  initial_item and initial_item.metadata.environment == "dev",
  "the example should record the active environment name"
)
check(
  initial_item and initial_item.metadata.body_file == "response.json",
  "valid JSON responses should use a JSON body file"
)
check(
  initial_item and initial_item.body == '{"machineCount":12}',
  "the persisted body should match the completed response"
)
check(
  initial_item and not initial_item.body:find("should-never-be-persisted", 1, true),
  "response headers must not leak into the body"
)

delay_bind = true
input_value = "delayed bind"
examples.run_and_save(source_a)
check(#examples._test.armed == 1, "run-and-save should keep its arm while Kulala queues the request")
check(
  delayed and examples._test.pending[delayed.context.id] == nil,
  "queued requests should not bind before before_request"
)
examples.bind(delayed.context, delayed.request)
check(#examples._test.armed == 0, "delayed before_request should consume the matching arm")
check(examples._test.pending[delayed.context.id] ~= nil, "delayed before_request should bind the exact context")
complete(delayed.context, '{"delayed":true}')
delay_bind = false

local metadata_text = table.concat(vim.fn.readfile(initial_item.metadata_path, "b"), "\n")
check(
  not metadata_text:find("X-Api-Key", 1, true)
    and not metadata_text:find("Authorization", 1, true)
    and not metadata_text:find("should-never-be-persisted", 1, true),
  "metadata must not persist response or resolved request headers"
)

vim.api.nvim_set_current_buf(source_a)
input_value = "slow a"
examples.run_and_save(source_a)
local context_a = started[#started]
vim.api.nvim_set_current_buf(source_b)
input_value = "fast b"
examples.run_and_save(source_b)
local context_b = started[#started]
complete(context_b, '{"source":"b"}')
complete(context_a, '{"source":"a"}')

items = examples.list(project_root)
local bodies = {}
for _, item in ipairs(items) do
  bodies[item.metadata.name] = item.body
end
check(#items == 4, "concurrent named captures should persist independently")
check(bodies["slow a"] == '{"source":"a"}', "late response A should retain example A ownership")
check(bodies["fast b"] == '{"source":"b"}', "early response B should retain example B ownership")

local run_count = #started
vim.api.nvim_set_current_buf(source_a)
input_value = "normal dev"
overwrite_choice = "Cancel"
examples.run_and_save(source_a)
check(#started == run_count, "cancelling an overwrite should not send another request")
check(examples.list(project_root)[1] ~= nil, "cancelling overwrite should preserve the existing example")

overwrite_choice = "Overwrite"
examples.run_and_save(source_a)
check(#started == run_count + 1, "confirming overwrite should send one replacement request")
complete(started[#started], "plain replacement", 400, "text/plain")
items = examples.list(project_root)
local replacement
for _, item in ipairs(items) do
  if item.metadata.name == "normal dev" then replacement = item end
end
check(replacement and replacement.body == "plain replacement", "overwrite should replace the example body")
check(replacement and replacement.metadata.status == 400, "HTTP error responses should be valid named examples")
check(replacement and replacement.metadata.body_file == "response.txt", "non-JSON responses should use text files")
check(
  replacement and vim.uv.fs_stat(vim.fs.joinpath(vim.fs.dirname(replacement.metadata_path), "response.json")) == nil,
  "overwriting with another body type should remove the obsolete body file"
)

local unnamed = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(unnamed, project_root .. "/requests/unnamed.http")
vim.api.nvim_buf_set_lines(unnamed, 0, -1, false, { "GRAPHQL {{URL}}", "", "query Test { __typename }" })
vim.bo[unnamed].filetype = "http"
vim.api.nvim_set_current_buf(unnamed)
run_count = #started
input_value = "must not run"
examples.run_and_save(unnamed)
check(#started == run_count, "an unnamed request block should be rejected before sending")

local original_snacks = package.loaded["snacks"]
package.loaded["snacks"] = {
  picker = function(options) picker_options = options end,
}
vim.api.nvim_set_current_buf(source_a)
examples.browse(source_a)
check(picker_options and #picker_options.items == 4, "example picker should list persisted project examples")
check(
  picker_options and picker_options.items[1].metadata.source == "requests/a.http",
  "example picker should prioritize examples from the current source file"
)
check(
  picker_options and picker_options.items[1].metadata.request_name == "DailyActiveMachines",
  "example picker should prioritize the current request block within that source file"
)
local formatted = picker_options and picker_options.format(picker_options.items[1]) or {}
local formatted_text = table.concat(vim.tbl_map(function(part) return part[1] end, formatted), "\n")
check(formatted[1] and formatted[1][1] == "● ", "examples from the focused buffer should show a marker")
check(
  formatted[2] and formatted[2][2] == "Normal" and formatted[3][2] == "Comment",
  "focused-buffer examples should retain neutral text colors"
)
check(formatted_text:find("requests/a.http", 1, true) ~= nil, "example picker should display the source file")
check(
  picker_options.items[1].text:find("requests/a.http", 1, true) ~= nil,
  "example picker filtering should include the source file path"
)
local other_source
for _, item in ipairs(picker_options.items) do
  if item.metadata.source == "requests/b.http" then
    other_source = item
    break
  end
end
local other_formatted = other_source and picker_options.format(other_source) or {}
check(
  other_formatted[1] and other_formatted[1][1] == "  " and other_formatted[2][2] == "Normal",
  "examples from other buffers should retain the neutral formatting"
)
local preview_buf = vim.api.nvim_create_buf(false, true)
picker_options.preview({ item = picker_options.items[1], buf = preview_buf })
local preview_text = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
check(preview_text:find("# ", 1, true) ~= nil, "example picker should render a metadata and body preview")
check(not preview_text:find("X-Api-Key", 1, true), "example preview must not expose response headers")
vim.api.nvim_buf_delete(preview_buf, { force = true })
package.loaded["snacks"] = original_snacks

local source_win = vim.api.nvim_get_current_win()
local viewer = examples.open_example(replacement, source_a, source_win)
check(viewer and vim.bo[viewer].filetype == "kulala_example", "full example should use a dedicated filetype")
check(viewer and not vim.bo[viewer].buflisted, "full example viewer should stay out of normal buffers")
check(viewer and vim.bo[viewer].readonly and not vim.bo[viewer].modifiable, "full example should be read-only")
check(
  viewer and table.concat(vim.api.nvim_buf_get_lines(viewer, 0, -1, false), "\n") == "plain replacement",
  "full example viewer should show the complete persisted body"
)
vim.api.nvim_buf_call(viewer, function() vim.cmd("normal q") end)
check(vim.api.nvim_get_current_buf() == source_a, "closing the full example should restore its source request")

input_value = "from-result"
examples.save_response({
  name = "DailyActiveMachines",
  file = vim.api.nvim_buf_get_name(source_a),
  line = 1,
  method = "POST",
  response_code = 200,
  body = '{"from":"result"}',
  headers_tbl = { ["Content-Type"] = "application/json" },
}, source_a)
local from_result
for _, item in ipairs(examples.list(project_root)) do
  if item.metadata.name == "from-result" then from_result = item end
end
check(
  from_result and from_result.body == '{"from":"result"}',
  "an existing result should be saveable without rerunning"
)
local renamed = from_result and examples.rename_item(from_result, "renamed-result")
check(renamed and renamed.metadata.name == "renamed-result", "picker rename should move and update metadata")
check(renamed and vim.uv.fs_stat(renamed.metadata_path) ~= nil, "renamed example metadata should remain readable")
check(renamed and examples.delete_item(renamed), "picker delete should remove a confirmed example directory")
check(not (renamed and vim.uv.fs_stat(renamed.metadata_path)), "deleted examples should no longer exist on disk")

vim.api.nvim_set_current_buf(source_a)
vim.api.nvim_buf_set_lines(source_a, -1, -1, false, {
  "",
  "### NoSavedExamples",
  "GET {{URL}}/empty",
})
examples.refresh(source_a)
local indicator_marks =
  vim.api.nvim_buf_get_extmarks(source_a, vim.api.nvim_get_namespaces().kulala_examples, 0, -1, { details = true })
check(#indicator_marks == 1, "only request blocks with saved examples should receive an indicator")
check(
  indicator_marks[1] and indicator_marks[1][4] and indicator_marks[1][4].virt_text[1][1] == "  Examples: 3",
  "request indicator should show the saved example count"
)
check(
  indicator_marks[1] and indicator_marks[1][4] and indicator_marks[1][4].virt_text_pos == "eol",
  "request indicator should appear beside the block header instead of at the far right"
)

vim.ui.input = original_input
vim.ui.select = original_select
for _, bufnr in ipairs({ source_a, source_b, unnamed }) do
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end
for _, name in ipairs(dependency_names) do
  package.loaded[name] = originals[name]
end
vim.fn.delete(test_root, "rf")

if #failures > 0 then
  io.stderr:write(
    ("Kulala examples test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Kulala examples test passed: %d assertions"):format(assertions))
