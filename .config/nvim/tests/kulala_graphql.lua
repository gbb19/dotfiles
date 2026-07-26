local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local loaded, load_error = pcall(require, "plugins.kulala")
check(loaded, "Kulala configuration should load for GraphQL context tests: " .. tostring(load_error))

local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(source)
vim.api.nvim_buf_set_name(source, "/tmp/kulala-graphql-context.http")
vim.bo[source].filetype = "http"
vim.api.nvim_buf_set_lines(source, 0, -1, false, {
  "### Query",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyFrequentFailureCauses {",
  "  dailyFrequentFailureCauses {",
  "    category",
  "    error {",
  "      errorCode",
  "      descriptionEn",
  "      ",
  "    }",
  "    ",
  "  }",
  "}",
})
pcall(vim.treesitter.start, source)
vim.wait(200)

local graphql = require("plugins.kulala.graphql")
check(
  graphql.is_context(source, 9, 6),
  "embedded GraphQL HTTP buffers should expose completion context after Tree-sitter injection starts"
)
local shorthand = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(shorthand, "/tmp/kulala-graphql-shorthand.http")
vim.bo[shorthand].filetype = "http"
vim.api.nvim_buf_set_lines(shorthand, 0, -1, false, {
  "### test 3",
  "GRAPHQL {{URL}}",
  "",
  "query tes {",
  "  ",
  "}",
})
check(
  graphql.is_context(shorthand, 4, 2),
  "GraphQL completion should support shorthand GRAPHQL URLs without HTTP/1.1"
)
local parent_lines, parent_position = graphql.build_probe(source, 11, 4)
local parent_probe = table.concat(parent_lines or {}, "\n")
check(type(parent_lines) == "table", "parent GraphQL selection should produce a completion probe")
check(
  parent_probe:find("dailyFrequentFailureCauses {", 1, true) ~= nil,
  "parent probe should preserve the field path"
)
check(
  parent_probe:find("error {", 1, true) == nil,
  "parent probe must remove a previously closed nested selection"
)
check(parent_position and parent_position.line > 0, "parent probe should expose an LSP cursor position")

local nested_lines = graphql.build_probe(source, 9, 6)
local nested_probe = table.concat(nested_lines or {}, "\n")
check(
  nested_probe:find("dailyFrequentFailureCauses {", 1, true) ~= nil
    and nested_probe:find("error {", 1, true) ~= nil,
  "nested probe should preserve every active GraphQL field ancestor"
)

local variables = vim.api.nvim_create_buf(false, true)
vim.bo[variables].filetype = "http"
vim.api.nvim_buf_set_lines(variables, 0, -1, false, {
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyMachineRefillSummary($filter: DailyMachineRefillFilter) {",
  "  dailyMachineRefillSummary(filter: $filter) {",
  "    machineCriteriaToday",
  "  }",
  "}",
  "",
  '{ "filter": { "refillType": "FULL" } }',
})
local variable_lines, _, variable_context = graphql.build_probe(variables, 8, 30)
check(type(variable_lines) == "table", "JSON variables should produce a GraphQL variable probe")
check(
  variable_context and variable_context.input_field == "refillType",
  "JSON variables should identify the innermost input field for enum completion"
)
vim.api.nvim_buf_delete(variables, { force = true })

local original_get_clients = vim.lsp.get_clients
local original_attach = vim.lsp.buf_attach_client
local original_preview = vim.lsp.util.open_floating_preview
local request_count = 0
local attached_scratch
local preview_lines
local preview_options
local fake_client = {
  id = 9001,
  name = "kulala-core-lsp",
}

function fake_client:supports_method(method)
  return method == "textDocument/completion"
end

function fake_client:request(method, params, callback)
  request_count = request_count + 1
  check(method == "textDocument/completion", "GraphQL integration should request completion, not hover")
  local scratch = vim.uri_to_bufnr(params.textDocument.uri)
  local probe = table.concat(vim.api.nvim_buf_get_lines(scratch, 0, -1, false), "\n")
  local items
  if probe:find("error {", 1, true) then
    items = {
      { label = "descriptionEn", detail = "String" },
      { label = "errorCode", detail = "String!" },
    }
  else
    items = {
      {
        label = "category",
        detail = "FailureCategory!",
        documentation = { kind = "markdown", value = "Failure category documentation." },
        textEdit = {
          newText = "category",
          range = {
            start = { line = 0, character = 0 },
            ["end"] = { line = 0, character = 0 },
          },
        },
        additionalTextEdits = {},
      },
      { label = "error", detail = "FailureError" },
      { label = "machineImpacted", detail = "Int!" },
    }
  end
  callback(nil, { isIncomplete = false, items = items })
  return true, request_count
end

function fake_client:cancel_request() end

vim.lsp.get_clients = function(opts)
  if opts and opts.bufnr == source then return { fake_client } end
  return {}
end
vim.lsp.buf_attach_client = function(bufnr, client_id)
  if client_id == fake_client.id then attached_scratch = bufnr end
  return true
end

local parent_items
graphql.request(source, 11, 4, function(error, response)
  check(error == nil, "context-correct parent completion should succeed")
  parent_items = graphql.items(response)
end)
check(attached_scratch ~= nil, "completion should use a synthetic HTTP scratch buffer")
check(parent_items and #parent_items == 3, "parent completion should return only parent fields")
check(
  vim.tbl_contains(vim.tbl_map(function(item) return item.label end, parent_items), "category"),
  "parent completion should contain category"
)
check(
  not vim.tbl_contains(vim.tbl_map(function(item) return item.label end, parent_items), "descriptionEn"),
  "parent completion should not leak fields from the closed error selection"
)
check(
  parent_items
    and parent_items[1]
    and parent_items[1].textEdit == nil
    and parent_items[1].additionalTextEdits == nil,
  "synthetic scratch edit ranges must be removed before returning completion items"
)
check(
  attached_scratch and not vim.api.nvim_buf_is_valid(attached_scratch),
  "synthetic completion scratch should be deleted after the response"
)

vim.lsp.util.open_floating_preview = function(lines, _, options)
  preview_lines = lines
  preview_options = options
  return 0, 0
end
vim.api.nvim_win_set_cursor(0, { 6, 6 })
graphql.hover()
local preview = table.concat(preview_lines or {}, "\n")
check(preview:find("category", 1, true) ~= nil, "K should identify the GraphQL field")
check(preview:find("FailureCategory!", 1, true) ~= nil, "K should show the field type")
check(
  preview:find("Failure category documentation.", 1, true) ~= nil,
  "K should show schema documentation"
)
check(not preview:find("X-Api-Key", 1, true), "K must not show resolved authentication headers")
check(preview_options and preview_options.focusable == false, "GraphQL field documentation should not steal focus")

vim.lsp.get_clients = original_get_clients
vim.lsp.buf_attach_client = original_attach
vim.lsp.util.open_floating_preview = original_preview
vim.api.nvim_buf_delete(source, { force = true })

if #failures > 0 then
  io.stderr:write(("Kulala GraphQL context test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala GraphQL context test passed: %d assertions"):format(assertions))
