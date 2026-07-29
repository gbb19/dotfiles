-- Verify database statusline and winbar components.
local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_buf = vim.api.nvim_get_current_buf()
local statusline = require("plugins.database.statusline")

local sql_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(sql_buf, "/tmp/database-statusline.sql")
vim.bo[sql_buf].filetype = "sql"
vim.api.nvim_set_current_buf(sql_buf)

check(statusline.status() == "󰆼 NONE", "unbound SQL buffers should display the empty connection state")
check(statusline.color() == "LualineGitBlame", "unbound SQL buffers should keep the subdued highlight")

vim.b[sql_buf].db_profile = "default"
vim.b[sql_buf].db_service = "sales/dev"
vim.b[sql_buf].db_connection_status = "connecting"

check(statusline.target_buffer() == sql_buf, "SQL buffers should resolve themselves as the status target")
check(
  statusline.status() == "󰆼 SALES/DEV [connecting...]",
  "default profiles should display their resolved service name"
)
check(statusline.color() == "DiagnosticWarn", "connecting databases should use the warning highlight")

vim.b[sql_buf].db_profile = "production"
vim.b[sql_buf].db_connection_status = "connected"
check(
  statusline.status() == "󰆼 PRODUCTION [connected] WARNING",
  "production profiles should display an explicit warning"
)
check(statusline.color() == "DiagnosticError", "production databases should use the error highlight")

local lualine_config = require("lualine").get_config()
local configured_status = vim.iter(lualine_config.sections.lualine_x):any(function(component)
  return type(component) == "table"
    and component[1] == statusline.status
    and component.color == statusline.color
end)
check(configured_status, "lualine_x should contain the Database status component")

local configured_runtime = vim.iter(lualine_config.winbar.lualine_c):any(function(component)
  return type(component) == "table" and component[1] == statusline.runtime
end)
check(configured_runtime, "the winbar should contain the Database runtime component")

local result_buf = vim.api.nvim_create_buf(false, true)
vim.bo[result_buf].filetype = "database_result"
vim.b[result_buf].sql_source_path = vim.api.nvim_buf_get_name(sql_buf)
vim.b[result_buf].db = { runtime = 0.1254 }
vim.api.nvim_set_current_buf(result_buf)

check(statusline.target_buffer() == sql_buf, "result buffers should resolve their SQL source buffer")
check(
  statusline.status() == "󰆼 PRODUCTION [connected] WARNING",
  "result buffers should display their SQL source connection"
)
check(statusline.runtime() == "Exec: 0.125s", "result runtime should be formatted for the winbar")
check(vim.b[result_buf].db_runtime == nil, "rendering runtime must not mutate buffer state")

vim.b[result_buf].db_runtime = "0.500s"
vim.b[result_buf].db_output_bytes = 1536
check(
  statusline.runtime() == "Exec: 0.500s | Output: 1.5 KiB",
  "runtime and output size should share the result winbar"
)
check(statusline.format_bytes(0) == "0 B", "zero-byte output formatting changed")
check(statusline.format_bytes(1024 * 1024) == "1.00 MiB", "MiB output formatting changed")

vim.bo[result_buf].filetype = "lua"
check(statusline.target_buffer() == nil, "unrelated buffers should not resolve a Database target")
check(statusline.status() == "", "unrelated buffers should hide the Database status")
check(statusline.runtime() == "", "unrelated buffers should hide the Database runtime")

vim.api.nvim_set_current_buf(original_buf)
vim.api.nvim_buf_delete(result_buf, { force = true })
vim.api.nvim_buf_delete(sql_buf, { force = true })

if #failures > 0 then
  io.stderr:write(("Database statusline test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Database statusline test passed: %d assertions"):format(assertions))
