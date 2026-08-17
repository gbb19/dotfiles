-- Entry point for custom database tooling.
-- Configures autocommands, auto-connections, and routes buffer-local keymaps.

if not require("core.workspace_security").require_trusted("Database tooling") then return end

local M = {}

-- Create custom setup autocommand group
local group = vim.api.nvim_create_augroup("DatabaseCustomSetup", { clear = true })

function M.show_table_detail()
  return require("plugins.database.hover").show_table_detail()
end

function M.open_last_result()
  return require("plugins.database.results").open_last()
end

vim.api.nvim_create_user_command("DatabaseInspectTables", function()
  require("plugins.database.picker").inspect_tables()
end, { desc = "Inspect DB Schema & Tables (View Only)" })

local function setup_sql_buffer(args)
  require("plugins.database.buffers").setup_sql(args, {
    auto_bind = require("plugins.database.db").auto_bind,
    open_last_result = M.open_last_result,
    show_table_detail = M.show_table_detail,
  })
end

require("plugins.database.autocmds").setup({
  group = group,
  setup_sql = setup_sql_buffer,
})

-- Export the workflow API for callers that do not need internal modules.
M.run_sql_block = function() require("plugins.database.query").run_sql_block() end
M.copy_block_as_csv = function() require("plugins.database.query").copy_block_as_csv() end
M.copy_block_as_json = function() require("plugins.database.query").copy_block_as_json() end
M.switch_connection = function() require("plugins.database.db").switch_connection() end
M.browse_tables = function() require("plugins.database.picker").browse_tables() end
M.inspect_tables = function() require("plugins.database.picker").inspect_tables() end
M.switch_result_history = function() require("plugins.database.history").switch_result_history() end
M.clear_all_results = function() require("plugins.database.history").clear_all_results() end

-- Handle immediate load when the current buffer already belongs to this workflow.
if vim.bo.filetype == "sql" then
  setup_sql_buffer()
elseif vim.bo.filetype == "database_result" or vim.bo.filetype == "database_explain" then
  require("plugins.database.buffers").setup_result()
  require("plugins.database.rename").setup(0)
end

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = { "database_result", "database_explain" },
  callback = function(args)
    require("plugins.database.rename").setup(args.buf)
  end,
})

return M
