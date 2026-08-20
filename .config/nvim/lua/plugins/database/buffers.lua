-- SQL and database result buffer setup with buffer-local mappings.

local M = {}

---@class DatabaseSqlBufferHandlers
---@field auto_bind fun(bufnr: integer)
---@field open_last_result function
---@field show_table_detail function

--- Configure an SQL buffer and its local mappings.
--- @param args table
--- @param handlers DatabaseSqlBufferHandlers
function M.setup_sql(args, handlers)
  local bufnr = args and args.buf or vim.api.nvim_get_current_buf()
  vim.bo[bufnr].omnifunc = ""
  handlers.auto_bind(bufnr)

  local opts = { buf = bufnr, silent = true }
  vim.keymap.set(
    "n",
    "<leader>rr",
    require("plugins.database.query").run_sql_block,
    vim.tbl_extend("force", opts, { desc = "Run SQL Block" })
  )
  vim.keymap.set(
    "v",
    "<leader>rr",
    require("plugins.database.query").run_visual_selection,
    vim.tbl_extend("force", opts, { desc = "Run SQL Selection" })
  )

  vim.keymap.set(
    { "n", "v" },
    "<leader>rc",
    require("plugins.database.query").copy_block_as_csv,
    vim.tbl_extend("force", opts, { desc = "Copy Results as CSV" })
  )
  vim.keymap.set(
    { "n", "v" },
    "<leader>rj",
    require("plugins.database.query").copy_block_as_json,
    vim.tbl_extend("force", opts, { desc = "Copy Results as JSON" })
  )
  vim.keymap.set(
    "n",
    "<leader>rp",
    function() require("plugins.database.query").explain_query(false) end,
    vim.tbl_extend("force", opts, { desc = "Explain Performance (Clean)" })
  )
  vim.keymap.set(
    "n",
    "<leader>rv",
    function() require("plugins.database.query").explain_query(true) end,
    vim.tbl_extend("force", opts, { desc = "Explain Performance (Verbose)" })
  )
  vim.keymap.set(
    "n",
    "<leader>ro",
    handlers.open_last_result,
    vim.tbl_extend("force", opts, { desc = "Open Last Result for this SQL file" })
  )
  vim.keymap.set(
    "n",
    "<leader>rt",
    handlers.show_table_detail,
    vim.tbl_extend("force", opts, { desc = "Show Table Detail (Hover)" })
  )
  vim.keymap.set(
    "n",
    "K",
    handlers.show_table_detail,
    vim.tbl_extend("force", opts, { desc = "Show Table Detail (Hover)" })
  )
  vim.keymap.set(
    "n",
    "<leader>re",
    require("plugins.database.db").switch_connection,
    vim.tbl_extend("force", opts, { desc = "Switch Database Environment" })
  )
  vim.keymap.set(
    "n",
    "<leader>rf",
    function() require("plugins.database.picker").browse_tables({ view_only = false }) end,
    vim.tbl_extend("force", opts, { desc = "Find & Insert DB Table" })
  )
  vim.keymap.set(
    "n",
    "<leader>ri",
    require("plugins.database.picker").inspect_tables,
    vim.tbl_extend("force", opts, { desc = "Inspect DB Schema & Tables (View Only)" })
  )
  vim.keymap.set(
    "n",
    "<leader>rh",
    require("plugins.database.history").switch_result_history,
    vim.tbl_extend("force", opts, { desc = "Query Result History" })
  )
  vim.keymap.set(
    "n",
    "<leader>rx",
    require("plugins.database.history").clear_all_results,
    vim.tbl_extend("force", opts, { desc = "Clear Query History" })
  )
  vim.keymap.set(
    "n",
    "<leader>rk",
    function() require("plugins.database.runner").cancel(bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Cancel Database Query" })
  )
end

local function map_result_history(direction) require("plugins.database.history").cycle(direction) end

--- Configure a database result buffer and its local mappings.
--- @param args table
function M.setup_result(args)
  local bufnr = args and args.buf or vim.api.nvim_get_current_buf()
  require("plugins.database.format").truncate_result_buffer(bufnr)

  local wins = vim.fn.win_findbuf(bufnr)
  if #wins > 0 then
    local half_width = math.floor(vim.o.columns * 0.5)
    pcall(vim.api.nvim_win_set_width, wins[1], half_width)
    for _, win in ipairs(wins) do
      if vim.api.nvim_win_is_valid(win) then
        vim.wo[win].winfixbuf = true
        vim.wo[win].wrap = false
      end
    end
  end

  local opts = { buf = bufnr, silent = true }
  local cell = require("plugins.database.cell")
  local history = require("plugins.database.history")

  vim.keymap.set("n", "gz", cell.show_cell_detail, vim.tbl_extend("force", opts, { desc = "Inspect full cell value" }))
  vim.keymap.set(
    "n",
    "K",
    cell.show_cell_detail,
    vim.tbl_extend("force", opts, { desc = "Inspect full cell value (Hover)" })
  )
  vim.keymap.set(
    "n",
    "gW",
    function() require("plugins.database.format").toggle_result_column_width(bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Toggle fixed column width" })
  )
  vim.keymap.set(
    "n",
    "<Tab>",
    function() require("plugins.database.format").jump_column("next") end,
    vim.tbl_extend("force", opts, { desc = "Next Column" })
  )
  vim.keymap.set(
    "n",
    "<S-Tab>",
    function() require("plugins.database.format").jump_column("prev") end,
    vim.tbl_extend("force", opts, { desc = "Previous Column" })
  )
  vim.keymap.set("n", "gh", "1G", vim.tbl_extend("force", opts, { desc = "Jump to Header" }))
  vim.keymap.set(
    { "o", "x" },
    "ic",
    function() cell.select_cell(false) end,
    vim.tbl_extend("force", opts, { desc = "inner cell" })
  )
  vim.keymap.set(
    { "o", "x" },
    "ac",
    function() cell.select_cell(true) end,
    vim.tbl_extend("force", opts, { desc = "around cell" })
  )
  vim.keymap.set(
    "n",
    "yic",
    function() cell.yank_cell(false) end,
    vim.tbl_extend("force", opts, { desc = "Yank full inner cell" })
  )
  vim.keymap.set(
    "n",
    "yac",
    function() cell.yank_cell(true) end,
    vim.tbl_extend("force", opts, { desc = "Yank full around cell" })
  )
  vim.keymap.set(
    { "n", "x" },
    "yin",
    cell.yank_in_clause,
    vim.tbl_extend("force", opts, { desc = "Yank Column as SQL IN Condition" })
  )
  vim.keymap.set(
    { "n", "x" },
    "<leader>yi",
    cell.yank_in_clause,
    vim.tbl_extend("force", opts, { desc = "Yank Column as SQL IN Condition" })
  )
  vim.keymap.set(
    { "n", "x" },
    "yis",
    cell.yank_insert_statements,
    vim.tbl_extend("force", opts, { desc = "Yank Rows as SQL INSERT Statement" })
  )
  vim.keymap.set(
    { "n", "x" },
    "<leader>ys",
    cell.yank_insert_statements,
    vim.tbl_extend("force", opts, { desc = "Yank Rows as SQL INSERT Statement" })
  )
  vim.keymap.set(
    { "n", "x" },
    "<leader>yc",
    cell.yank_csv,
    vim.tbl_extend("force", opts, { desc = "Yank Rows as CSV" })
  )
  vim.keymap.set(
    { "n", "x" },
    "<leader>yj",
    cell.yank_json,
    vim.tbl_extend("force", opts, { desc = "Yank Rows as JSON" })
  )
  vim.keymap.set(
    { "n", "x" },
    "<leader>rc",
    cell.yank_csv,
    vim.tbl_extend("force", opts, { desc = "Yank Rows as CSV" })
  )
  vim.keymap.set("x", "yic", cell.yank_csv, vim.tbl_extend("force", opts, { desc = "Yank Rows as CSV" }))
  vim.keymap.set(
    "n",
    "<leader>bd",
    history.delete_current_result,
    vim.tbl_extend("force", opts, { desc = "Delete Result Buffer" })
  )
  vim.keymap.set(
    "n",
    "[b",
    function() map_result_history(-1) end,
    vim.tbl_extend("force", opts, { desc = "Previous Result Buffer" })
  )
  vim.keymap.set(
    "n",
    "]b",
    function() map_result_history(1) end,
    vim.tbl_extend("force", opts, { desc = "Next Result Buffer" })
  )
  vim.keymap.set(
    "n",
    "<leader>rh",
    history.switch_result_history,
    vim.tbl_extend("force", opts, { desc = "Query Result History" })
  )
  vim.keymap.set(
    "n",
    "<leader>rx",
    history.clear_all_results,
    vim.tbl_extend("force", opts, { desc = "Clear Query History" })
  )
end

return M
