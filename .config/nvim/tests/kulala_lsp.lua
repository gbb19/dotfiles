local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local request_path = vim.fn.tempname() .. ".http"
vim.fn.writefile({
  "### Query",
  "GRA",
}, request_path)

vim.cmd("edit " .. vim.fn.fnameescape(request_path))
local attached = vim.wait(10000, function()
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    if client.name == "kulala-core-lsp" then return true end
  end
  return false
end, 100)

check(vim.bo.filetype == "http", "*.http files should be detected as http")
check(attached, "Kulala LSP did not attach to a real HTTP file")

local clients = {}
local kulala_client
for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
  clients[client.name] = true
  if client.name == "kulala-core-lsp" then kulala_client = client end
end
check(clients["kulala-core-lsp"] == true, "kulala-core-lsp client is missing")
check(clients.graphql ~= true, "project GraphQL LSP must not attach to HTTP buffers")

if kulala_client then
  check(
    kulala_client:supports_method("textDocument/completion", 0),
    "Kulala LSP should advertise completion support"
  )

  local completion_done, completion_error, completion_response = false, nil, nil
  kulala_client:request("textDocument/completion", {
    textDocument = { uri = vim.uri_from_bufnr(0) },
    position = { line = 1, character = 3 },
    context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
  }, function(err, response)
    completion_error = err
    completion_response = response
    completion_done = true
  end, 0)
  check(vim.wait(10000, function() return completion_done end, 20), "Kulala completion request should finish")
  local completion_items = completion_response and (completion_response.items or completion_response) or {}
  check(
    completion_error == nil and #completion_items > 0,
    "Kulala completion for GRA should return HTTP request methods: "
      .. tostring(completion_error and vim.inspect(completion_error) or vim.inspect(completion_response))
  )
  local has_graphql_method = vim.iter(completion_items):any(function(item)
    return type(item.label) == "string" and vim.startswith(item.label:upper(), "GRA")
  end)
  check(
    has_graphql_method,
    "Kulala completion for GRA should include a prefix-matching method: " .. vim.inspect(completion_items)
  )

  -- Exercise the actual Blink pipeline, not only the underlying LSP response.
  -- This catches provider enablement, async delivery, fuzzy filtering, and menu
  -- visibility regressions which a direct client request cannot observe.
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  local blink = require("blink.cmp")
  require("blink.cmp.completion.windows.menu").force_auto_show()
  require("blink.cmp.completion.trigger").show({
    force = true,
    providers = { "lsp" },
    trigger_kind = "manual",
  })
  local blink_list = require("blink.cmp.completion.list")
  check(
    vim.wait(10000, function()
      return vim.iter(blink_list.items):any(function(item)
        return item.client_name == "kulala-core-lsp"
          and type(item.label) == "string"
          and vim.startswith(item.label:upper(), "GRA")
      end)
    end, 20),
    "Blink should retain Kulala's prefix-matching completion items: " .. vim.inspect(blink_list.items)
  )
  check(blink.is_menu_visible(), "Blink should show the menu after late Kulala completion items arrive")

  -- Repeat without Blink's manual force flag. This is the path used while the
  -- user types a keyword and validates our HTTP-only auto-show predicate.
  require("blink.cmp.completion.trigger").hide()
  require("blink.cmp.completion.windows.menu").close()
  require("blink.cmp.completion.trigger").show({
    force = true,
    providers = { "lsp" },
    trigger_kind = "keyword",
  })
  check(
    vim.wait(10000, function() return blink.is_menu_visible() end, 20),
    "Kulala completion should auto-show while typing in an HTTP buffer"
  )
end

local has_run_map = false
for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
  if map.lhs == " kr" and map.desc == "Kulala: Run Current Request" then
    has_run_map = true
    break
  end
end
check(has_run_map, "HTTP buffer mappings were not installed on the real file path")

local hover_map = vim.iter(vim.api.nvim_buf_get_keymap(0, "n")):find(function(map)
  return map.lhs == "K"
end)
check(
  hover_map and hover_map.desc == "Kulala: GraphQL Field Documentation",
  "Kulala LSP should replace unsafe hover fallback with GraphQL field documentation"
)

vim.cmd("bdelete!")
vim.fn.delete(request_path)

if #failures > 0 then
  io.stderr:write(("Kulala LSP smoke test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala LSP smoke test passed: %d assertions"):format(assertions))
