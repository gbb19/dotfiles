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
