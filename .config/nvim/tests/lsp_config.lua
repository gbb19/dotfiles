local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local ok, error_message = pcall(require, "plugins.lsp")
if not ok then
  io.stderr:write("LSP configuration failed to load: " .. tostring(error_message) .. "\n")
  vim.cmd("cquit 1")
end

local attach = require("plugins.lsp.attach")
local original_environment = package.loaded["plugins.kulala.environment"]
local original_inlay_enable = vim.lsp.inlay_hint.enable
local pending_enable
local enable_calls = {}
package.loaded["plugins.kulala.environment"] = {
  with_active = function(bufnr, callback)
    check(bufnr == vim.api.nvim_get_current_buf(), "Kulala inlay setup should wait on its attached buffer")
    pending_enable = callback
  end,
}
vim.lsp.inlay_hint.enable = function(enabled, filter)
  enable_calls[#enable_calls + 1] = { enabled = enabled, bufnr = filter.bufnr }
end

local current_buf = vim.api.nvim_get_current_buf()
attach.enable_inlay_hints({ name = "kulala-core-lsp" }, current_buf)
check(type(pending_enable) == "function", "Kulala inlay setup should wait for environment activation")
check(#enable_calls == 0, "Kulala should not request first-buffer hints before its environment is ready")
pending_enable()
check(
  #enable_calls == 1 and enable_calls[1].enabled and enable_calls[1].bufnr == current_buf,
  "Kulala should enable first-buffer hints after its environment becomes active"
)

attach.enable_inlay_hints({ name = "lua_ls" }, current_buf)
check(
  #enable_calls == 2 and enable_calls[2].enabled and enable_calls[2].bufnr == current_buf,
  "non-Kulala LSP inlay hints should remain immediate"
)

vim.lsp.inlay_hint.enable = original_inlay_enable
package.loaded["plugins.kulala.environment"] = original_environment

local function keymap(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == lhs then return map end
  end
end

for lhs, description in pairs({
  ["[d"] = "Go to Previous Diagnostic",
  ["]d"] = "Go to Next Diagnostic",
  ["[e"] = "Go to Previous Error",
  ["]e"] = "Go to Next Error",
  [" cy"] = "Copy / Yank Diagnostic Message",
}) do
  local map = keymap(lhs)
  check(map and map.desc == description, "LSP diagnostic keymap changed: " .. lhs)
end

local languages = require("languages")
for _, server in ipairs(languages.lsp_servers) do
  check(vim.lsp.config[server] ~= nil, "LSP server config missing: " .. server)
end

local mason_map = require("mason-lspconfig.mappings").get_mason_map()
for _, server in ipairs(languages.mason_servers) do
  check(
    mason_map.lspconfig_to_package[server] ~= nil,
    "Mason server must use an lspconfig name: " .. server
  )
end

local completion = require("plugins.lsp.completion")
local blink_config = require("blink.cmp.config")
check(
  vim.tbl_contains(blink_config.sources.per_filetype.http, "kulala_graphql"),
  "HTTP completion should include the context-correct Kulala GraphQL source"
)
check(
  blink_config.sources.providers.kulala_graphql.module == "plugins.kulala.completion",
  "Blink should load the local Kulala GraphQL completion provider"
)
local function sql_buffer(line)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].filetype = "sql"
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { line })
  vim.api.nvim_win_set_cursor(0, { 1, #line })
  return bufnr
end

local select_buf = sql_buffer("SELECT foo")
local select_tick = vim.b[select_buf].changedtick
check(completion.get_sql_context_cached() == "column", "SELECT context should prioritize columns")

local from_buf = sql_buffer("FROM users")
check(
  vim.b[from_buf].changedtick == select_tick,
  "SQL cache regression fixture requires matching changedtick values"
)
check(
  completion.get_sql_context_cached() == "table",
  "SQL context cache leaked across buffers with matching cursor and changedtick"
)
check(
  completion.detect_sql_context(from_buf, 1, #"users.", "users.") == "column",
  "qualified SQL identifier should prioritize columns"
)

vim.api.nvim_buf_delete(select_buf, { force = true })
vim.api.nvim_buf_delete(from_buf, { force = true })

if #failures > 0 then
  io.stderr:write(("LSP characterization failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("LSP characterization passed: %d assertions"):format(assertions))
