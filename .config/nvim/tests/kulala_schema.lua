local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(source)
vim.api.nvim_buf_set_name(source, "/tmp/kulala_schema.http")
vim.bo[source].filetype = "http"
vim.api.nvim_buf_set_lines(source, 0, -1, false, {
  "### test",
  "GRAPHQL {{URL}} HTTP/1.1",
  "X-Api-Key: {{x-api-key}}",
  "",
  "query Existing {",
  "  __typename",
  "}",
})
vim.api.nvim_win_set_cursor(0, { 6, 2 })

local schema = require("plugins.kulala.schema")
local original_lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
local prefix = schema.request_prefix(original_lines, 6)
check(type(prefix) == "table", "GraphQL request should produce a synthetic request prefix")
check(prefix and prefix[1] == "### __KulalaSchemaExplorer", "synthetic request should use an isolated name")
check(
  prefix and vim.tbl_contains(prefix, "X-Api-Key: {{x-api-key}}"),
  "synthetic request should preserve unresolved authentication headers"
)
check(prefix and not vim.tbl_contains(prefix, "query Existing {"), "synthetic prefix should exclude the original body")
check(
  schema.request_prefix({ "### REST", "GET https://example.test", "" }, 2) == nil,
  "non-GraphQL requests should not produce a schema probe"
)

local original_get_clients = vim.lsp.get_clients
local original_snacks = package.loaded.snacks
local original_kulala = package.loaded.kulala
local picker_options
local request_count = 0

local fake_client = { name = "kulala-core-lsp" }
function fake_client:supports_method(method)
  return method == "textDocument/completion"
end
function fake_client:request(method, params, callback)
  request_count = request_count + 1
  check(method == "textDocument/completion", "schema explorer should use the public LSP completion method")

  local scratch = vim.uri_to_bufnr(params.textDocument.uri)
  local lines = vim.api.nvim_buf_get_lines(scratch, 0, -1, false)
  local operation_line = lines[params.position.line]
  local operation = operation_line and operation_line:match("^(%w+)")
  local completion = operation == "query" and {
    label = "dailyCleanlinessScore",
    detail = "dailyCleanlinessScore: CleanlinessScore!",
    documentation = { kind = "markdown", value = "Daily cleanliness documentation." },
  } or {
    label = "createMachine",
    detail = "createMachine(input: MachineInput!): Machine!",
    documentation = "Creates a machine.",
  }
  callback(nil, { isIncomplete = false, items = { completion } })
  return true, request_count
end

vim.lsp.get_clients = function(opts)
  if opts and opts.bufnr == source then return { fake_client } end
  return {}
end
package.loaded.kulala = {
  get_selected_env = function() return "dev" end,
}
package.loaded.snacks = {
  picker = function(options) picker_options = options end,
}

schema.open()

check(request_count == 2, "schema explorer should request both Query and Mutation root completions")
check(type(picker_options) == "table", "schema explorer should open a Snacks picker")
check(picker_options and picker_options.title == "GraphQL Schema [dev]", "picker title should show the active environment")
check(picker_options and #picker_options.items == 2, "picker should combine Query and Mutation fields")
check(
  picker_options and picker_options.items[1].operation == "query"
    and picker_options.items[1].label == "dailyCleanlinessScore",
  "Query fields should be listed first"
)
check(
  picker_options and picker_options.items[2].operation == "mutation"
    and picker_options.items[2].label == "createMachine",
  "Mutation fields should be included"
)

local preview = vim.api.nvim_create_buf(false, true)
picker_options.preview({
  buf = preview,
  item = picker_options.items[1],
})
local preview_lines = vim.api.nvim_buf_get_lines(preview, 0, -1, false)
check(preview_lines[1] == "# Query.dailyCleanlinessScore", "preview should identify the root type and field")
check(
  vim.tbl_contains(preview_lines, "Daily cleanliness documentation."),
  "preview should render completion documentation"
)

local closed = false
picker_options.confirm({
  close = function() closed = true end,
}, picker_options.items[2])
vim.wait(100)
check(closed, "confirm should close the schema picker")
check(
  table.concat(vim.api.nvim_buf_get_lines(source, 0, -1, false), "\n"):find("createMachine", 1, true) ~= nil,
  "confirm should insert the selected root field at the original cursor"
)

vim.lsp.get_clients = original_get_clients
package.loaded.snacks = original_snacks
package.loaded.kulala = original_kulala
vim.api.nvim_buf_delete(preview, { force = true })
vim.api.nvim_buf_delete(source, { force = true })

if #failures > 0 then
  io.stderr:write(("Kulala schema explorer test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala schema explorer test passed: %d assertions"):format(assertions))
