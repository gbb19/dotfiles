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

local post_prefix = schema.request_prefix(
  { "### POST GQL", "POST https://example.test/graphql", "Authorization: Bearer token", "", "query { __typename }" },
  5
)
check(type(post_prefix) == "table", "POST GraphQL request should produce a synthetic request prefix")
check(
  post_prefix and post_prefix[2] == "GRAPHQL https://example.test/graphql HTTP/1.1",
  "POST request line should be converted to GRAPHQL request line for introspection probe"
)
check(
  post_prefix and vim.tbl_contains(post_prefix, "Authorization: Bearer token"),
  "POST prefix should preserve request headers"
)

local original_get_clients = vim.lsp.get_clients
local original_snacks = package.loaded.snacks
local original_kulala = package.loaded.kulala
local original_environment = package.loaded["plugins.kulala.environment"]
local picker_options
local request_count = 0
local scratch

local fake_client = { name = "kulala-core-lsp" }
function fake_client:supports_method(method) return method == "textDocument/completion" end
function fake_client:request(method, params, callback)
  request_count = request_count + 1
  check(method == "textDocument/completion", "schema explorer should only use the public LSP completion method")

  scratch = vim.uri_to_bufnr(params.textDocument.uri)
  local lines = vim.api.nvim_buf_get_lines(scratch, 0, -1, false)
  local context_line = lines[params.position.line]

  if context_line and context_line:match("^query%s") then
    callback(nil, {
      isIncomplete = false,
      items = {
        {
          label = "dailyCleanlinessScore",
          detail = "CleanlinessScore",
          documentation = { kind = "markdown", value = "Daily cleanliness documentation." },
        },
      },
    })
  elseif context_line and context_line:match("^mutation%s") then
    callback(nil, {
      isIncomplete = false,
      items = {
        {
          label = "createMachine",
          detail = "Machine",
          documentation = "Creates a machine.",
        },
      },
    })
  elseif context_line and context_line:match("%(%s*$") then
    callback(nil, {
      isIncomplete = false,
      items = {
        {
          label = "date",
          detail = "Date",
          documentation = "Report date.",
        },
      },
    })
  else
    callback(nil, {
      isIncomplete = false,
      items = {
        {
          label = "today",
          detail = "DailyScore!",
          documentation = "Today's score.",
        },
        {
          label = "last30Days",
          detail = "[DailyScore!]!",
          documentation = {
            kind = "markdown",
            value = "Historical scores.\nNewest first.",
          },
        },
      },
    })
  end
  return true, request_count
end

vim.lsp.get_clients = function(opts)
  if opts and opts.bufnr == source then return { fake_client } end
  return {}
end
package.loaded.kulala = {
  get_selected_env = function() return "dev" end,
}
package.loaded["plugins.kulala.environment"] = {
  get = function(bufnr)
    check(bufnr == source, "schema explorer should resolve the environment from its source buffer")
    return "dev"
  end,
}
package.loaded.snacks = {
  picker = function(options) picker_options = options end,
}

schema.open()

check(request_count == 2, "schema explorer should request both Query and Mutation root completions")
check(type(picker_options) == "table", "schema explorer should open a Snacks picker")
check(
  picker_options and picker_options.title == "GraphQL Schema [dev]",
  "picker title should show the active environment"
)
check(picker_options and #picker_options.items == 2, "picker should combine Query and Mutation fields")
check(
  picker_options
    and picker_options.items[1].operation == "query"
    and picker_options.items[1].label == "dailyCleanlinessScore",
  "Query fields should be listed first"
)
check(
  picker_options
    and picker_options.items[2].operation == "mutation"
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
  vim.tbl_contains(preview_lines, "Type: `CleanlinessScore`"),
  "preview should render the named return type from completion"
)
check(
  vim.tbl_contains(preview_lines, "Daily cleanliness documentation."),
  "preview should render root-field schema documentation"
)
check(vim.tbl_contains(preview_lines, "## Arguments (1)"), "preview should list root-field arguments")
check(vim.tbl_contains(preview_lines, "- `date` → `Date`"), "preview should render each argument and its named type")
check(vim.tbl_contains(preview_lines, "## Fields (2)"), "preview should list child fields")
check(
  vim.tbl_contains(preview_lines, "- `today` → `DailyScore!`"),
  "preview should render each child field and its type"
)
check(
  vim.tbl_contains(preview_lines, "  Newest first."),
  "preview should render multiline child-field documentation as separate buffer lines"
)
check(
  not table.concat(preview_lines, "\n"):find("X-Api-Key", 1, true),
  "preview must not expose resolved request headers"
)
check(
  not table.concat(preview_lines, "\n"):find("POST https://", 1, true),
  "preview must not expose the resolved HTTP request"
)
check(request_count == 4, "preview should use argument and nested-field completion requests")

picker_options.preview({
  buf = preview,
  item = picker_options.items[1],
})
check(request_count == 4, "preview details should be cached per root field")

local closed = false
picker_options.confirm({
  close = function()
    closed = true
    picker_options.on_close()
  end,
}, picker_options.items[2])
vim.wait(100)
check(closed, "confirm should close the schema picker")
check(scratch and not vim.api.nvim_buf_is_valid(scratch), "closing the picker should delete its scratch buffer")
check(
  table.concat(vim.api.nvim_buf_get_lines(source, 0, -1, false), "\n"):find("createMachine", 1, true) ~= nil,
  "confirm should insert the selected root field at the original cursor"
)

vim.lsp.get_clients = original_get_clients
package.loaded.snacks = original_snacks
package.loaded.kulala = original_kulala
package.loaded["plugins.kulala.environment"] = original_environment
vim.api.nvim_buf_delete(preview, { force = true })
vim.api.nvim_buf_delete(source, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Kulala schema explorer test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Kulala schema explorer test passed: %d assertions"):format(assertions))
