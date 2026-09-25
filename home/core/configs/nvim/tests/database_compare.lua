-- Display any number of table schemas as independent columns.
local compare = require("plugins.database.compare")
local shared = require("plugins.database.shared")
local failures, assertions = {}, 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local names = { "machines.work_order_candidate", 'machines."refillOrderCandidate"', "machines.third" }
local columns = {
  [names[1]] = {
    { col = "id", detail = "integer" },
    { col = "shared", detail = "text | nullable" },
    { col = "left_only", detail = "boolean" },
  },
  [names[2]] = {
    { col = "id", detail = "integer" },
    { col = "shared", detail = "varchar(50) | nullable" },
    { col = "right_only", detail = "date" },
  },
  [names[3]] = {
    { col = "id", detail = "integer" },
    { col = "shared", detail = "text | nullable" },
  },
}

local lines, decorations = compare._test.format_schemas(names, columns)
check(lines[1] == "Table schemas · 3 tables", "schema view should identify all selected tables")
check(lines[4]:find(names[1], 1, true) and lines[4]:find(names[3], 1, true), "each table needs its own heading")
check(lines[6]:find("column", 1, true) and lines[6]:find("type", 1, true), "field and type labels should be visible")
check(lines[8]:find("id", 1, true) and lines[8]:find("integer", 1, true), "first fields should appear side by side")
check(lines[9]:find("text (nullable)", 1, true), "nullable columns should be clear without a legend")
check(
  lines[9]:find("left_only", 1, true) and lines[9]:find("right_only", 1, true),
  "each table should sort fields alphabetically"
)
check(lines[10]:find("shared", 1, true), "alphabetical sorting should place shared after left_only")
check(columns[names[1]][2].col == "shared", "schema view should not reorder fetched metadata in place")
local case_lines = compare._test.format_schemas({ "a", "b" }, {
  a = {
    { col = "zeta", detail = "text" },
    { col = "Apple", detail = "text" },
    { col = "beta", detail = "text" },
  },
  b = { { col = "other", detail = "text" } },
})
check(
  case_lines[8]:find("Apple", 1, true) and case_lines[9]:find("beta", 1, true) and case_lines[10]:find("zeta", 1, true),
  "alphabetical sorting should ignore case"
)
check(#decorations == 6, "same-name fields should receive a color in each of three tables")
check(
  decorations[1].group == decorations[2].group and decorations[2].group == decorations[3].group,
  "each member of a pair should have the same color"
)
check(decorations[1].group ~= decorations[4].group, "different pairs should use distinct colors")

local semantic_names = { "a", "b", "c" }
local semantic_columns = {
  a = { { col = "operator", detail = "varchar(255)" } },
  b = { { col = "created_by", detail = "varchar(255)" } },
  c = { { col = "user", detail = "varchar(255)" } },
}
local semantic_lines = compare._test.format_schemas(semantic_names, semantic_columns)
check(
  semantic_lines[8]:find("operator", 1, true)
    and semantic_lines[8]:find("created_by", 1, true)
    and semantic_lines[8]:find("user", 1, true),
  "different field names should remain directly visible across tables"
)
local semantic_links = {
  { left = { table_name = "a", column = "operator" }, right = { table_name = "b", column = "created_by" } },
  { left = { table_name = "a", column = "operator" }, right = { table_name = "c", column = "user" } },
}
local linked_lines, linked_colors = compare._test.format_schemas(semantic_names, semantic_columns, semantic_links)
check(#linked_colors == 3, "one semantic pair may include three tables")
check(
  linked_lines[8]:find("[1] operator", 1, true)
    and linked_lines[8]:find("[1] created_by", 1, true)
    and linked_lines[8]:find("[1] user", 1, true),
  "manually paired fields should share a visible number"
)
check(
  linked_colors[1].group == linked_colors[2].group and linked_colors[2].group == linked_colors[3].group,
  "manually paired fields should share a color"
)
local staggered_columns = {
  a = { { col = "first", detail = "text" }, semantic_columns.a[1] },
  b = { semantic_columns.b[1] },
  c = { { col = "alpha", detail = "text" }, { col = "beta", detail = "text" }, semantic_columns.c[1] },
}
local staggered_lines, staggered_colors =
  compare._test.format_schemas(semantic_names, staggered_columns, semantic_links)
check(
  staggered_lines[9]:find("[1] operator", 1, true)
    and staggered_lines[8]:find("[1] created_by", 1, true)
    and staggered_lines[10]:find("[1] user", 1, true),
  "paired fields at different row positions should keep one visible pair number"
)
check(#staggered_colors == 3, "fields at different row positions should all receive pair color")

local original_fetch = shared.fetch_columns_async
local requests = {}
shared.fetch_columns_async = function(_, name, bufnr, callback)
  requests[#requests + 1] = { name = name, bufnr = bufnr, callback = callback }
end

local source_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(source_buf, vim.fn.tempname() .. ".sql")
vim.api.nvim_set_current_buf(source_buf)
vim.b[source_buf].db = "postgresql://test@localhost/test"
local source_win = vim.api.nvim_get_current_win()
local source = { buf = source_buf, win = source_win, db_url = vim.b[source_buf].db }
local function current(s)
  return vim.api.nvim_buf_is_valid(s.buf)
    and vim.api.nvim_win_is_valid(s.win)
    and vim.api.nvim_win_get_buf(s.win) == s.buf
    and vim.b[s.buf].db == s.db_url
end
local items = vim.tbl_map(function(name) return { tbl_name = name } end, names)

compare.open(items, source, current)
local view_win = vim.api.nvim_get_current_win()
local view_buf = vim.api.nvim_get_current_buf()
check(#requests == 1 and requests[1].name == names[1], "comparison should begin loading the first table")
check(vim.bo[view_buf].buftype == "nofile" and not vim.bo[view_buf].modifiable, "comparison should be read-only")
requests[1].callback(columns[names[1]])
check(#requests == 2 and requests[2].name == names[2], "comparison should load second table")
requests[2].callback(columns[names[2]])
check(#requests == 3 and requests[3].name == names[3], "comparison should load third table")
requests[3].callback(columns[names[3]])
local output = vim.api.nvim_buf_get_lines(view_buf, 0, -1, false)
check(output[1] == "Table schemas · 3 tables", "schema view should render all selected tables")
check(
  output[9]:find("left_only", 1, true) and output[9]:find("right_only", 1, true),
  "view should use alphabetical order"
)

local close, pair, undo, extra_action
for _, map in ipairs(vim.api.nvim_buf_get_keymap(view_buf, "n")) do
  if map.lhs == "q" then close = map.callback end
  if map.lhs == "m" then pair = map.callback end
  if map.lhs == "u" then undo = map.callback end
  if map.lhs == "gD" then extra_action = true end
end
check(type(close) == "function", "schema view should offer a close key")
check(type(pair) == "function" and type(undo) == "function", "schema view should support pairing and undo")
check(not extra_action, "schema view should not require a separate diff filter")
local original_select = vim.ui.select
local selections = 0
vim.ui.select = function(options, _, callback)
  selections = selections + 1
  callback(options[1])
end
vim.api.nvim_win_set_cursor(view_win, { 9, 0 })
if pair then pair() end
vim.ui.select = original_select
local paired_output = vim.api.nvim_buf_get_lines(view_buf, 0, -1, false)
check(selections == 1, "pairing from the current field should need only one selection")
check(
  paired_output[9]:find("[3] left_only", 1, true) and paired_output[9]:find("[3] right_only", 1, true),
  "paired fields should keep their alphabetical rows while gaining a shared number"
)
local marks_after_pair = vim.api.nvim_buf_get_extmarks(view_buf, compare._test.namespace, 0, -1, {})
check(#marks_after_pair == 8, "manual pair should color both additional fields")
if undo then undo() end
local undone_output = vim.api.nvim_buf_get_lines(view_buf, 0, -1, false)
check(
  not undone_output[9]:find("[3]", 1, true) and undone_output[9]:find("left_only", 1, true),
  "undo should clear the manual pair without changing field order"
)

vim.api.nvim_set_current_win(source_win)
compare.open(items, source, current)
check(not vim.api.nvim_win_is_valid(view_win), "new comparison should close the old pane")
local newer_view = vim.api.nvim_get_current_win()
vim.b[source_buf].db = "postgresql://test@localhost/other"
local count = #requests
requests[count].callback(columns[names[1]])
check(#requests == count, "switched connection must invalidate pending comparison")
check(
  vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(newer_view), 0, 1, false)[1]:find("cancelled", 1, true) ~= nil,
  "stale comparison should stop showing a loading message"
)
vim.api.nvim_win_close(newer_view, true)
shared.fetch_columns_async = original_fetch

-- The picker must preserve raw identifier case when it builds SQL.
vim.api.nvim_set_current_win(source_win)
local picker_module = require("plugins.database.picker")
local quote_table_name = picker_module._test.quote_table_name
check(
  quote_table_name("postgresql://localhost/test", "machines", "refillOrderCandidate")
    == '"machines"."refillOrderCandidate"',
  "PostgreSQL table names should retain case in generated SQL"
)
check(
  quote_table_name("postgresql://localhost/test", 'odd"schema', 'odd"table') == '"odd""schema"."odd""table"',
  "embedded PostgreSQL identifier quotes should be escaped"
)
check(
  quote_table_name("mysql://localhost/test", "machines", "refillOrderCandidate") == "`machines`.`refillOrderCandidate`",
  "MySQL table names should use backticks"
)
check(
  quote_table_name("sqlite:///tmp/test.db", "main", "refillOrderCandidate") == '"main"."refillOrderCandidate"',
  "SQLite table names should use double quotes"
)
local original_tables = shared.fetch_tables_async
local snacks = require("snacks")
local original_picker = snacks.picker
local original_open = compare.open
local picker_options, compared
shared.fetch_tables_async = function(_, _, _, callback)
  callback({
    { schema = "machines", name = "work_order_candidate" },
    { schema = "machines", name = "refillOrderCandidate" },
    { schema = "machines", name = "third" },
  }, { code = 0 })
end
snacks.picker = function(options) picker_options = options end
compare.open = function(selected) compared = selected end
picker_module.inspect_tables()
check(picker_options and #picker_options.items == 3, "inspect picker should expose three tables")
check(
  picker_options and picker_options.items[2].sql_name == '"machines"."refillOrderCandidate"',
  "picker items should retain a quoted SQL name separately from their display name"
)
if picker_options then
  local picker = {
    selected = function() return picker_options.items end,
    close = function() end,
  }
  picker_options.confirm(picker, picker_options.items[1])
  vim.wait(100, function() return compared ~= nil end)
end
check(compared and #compared == 3, "confirming multiple picker selections should compare all of them")
local query_module = require("plugins.database.query")
local original_run_query = query_module.run_query_async
local executed_sql
query_module.run_query_async = function(_, sql) executed_sql = sql end
picker_options.confirm({ selected = function() return {} end, close = function() end }, picker_options.items[2])
vim.wait(100, function() return executed_sql ~= nil end)
check(
  executed_sql == 'SELECT * FROM "machines"."refillOrderCandidate" LIMIT 50;',
  "confirming one table should query its exact quoted identifier"
)
query_module.run_query_async = original_run_query

vim.api.nvim_buf_set_lines(source_buf, 0, -1, false, { "SELECT " })
vim.api.nvim_win_set_cursor(source_win, { 1, 6 })
picker_module.browse_tables({ view_only = false })
local inserted_item = picker_options and picker_options.items[2]
if inserted_item then
  picker_options.confirm({ close = function() end }, inserted_item)
  vim.wait(
    100,
    function()
      return vim.api.nvim_buf_get_lines(source_buf, 0, 1, false)[1]:find("refillOrderCandidate", 1, true) ~= nil
    end
  )
end
check(
  vim.api.nvim_buf_get_lines(source_buf, 0, 1, false)[1] == 'SELECT "machines"."refillOrderCandidate"',
  "insert-table picker should write an exact quoted identifier"
)
shared.fetch_tables_async = original_tables
snacks.picker = original_picker
compare.open = original_open
vim.api.nvim_buf_delete(source_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Database comparison failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Database comparison passed: %d assertions"):format(assertions))
