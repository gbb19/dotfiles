-- Characterize database runtime APIs and mappings.
local database = require("plugins.database")
local cell = require("plugins.database.cell")
local query = require("plugins.database.query")

local failures = {}
local assertions = 0

-- Keep clipboard assertions deterministic in headless environments.
local clipboard_lines = {}
local function copy(lines)
  clipboard_lines = lines
end
vim.g.clipboard = {
  name = "test",
  copy = {
    ["+"] = copy,
    ["*"] = copy,
  },
  paste = {
    ["+"] = function() return clipboard_lines end,
    ["*"] = function() return clipboard_lines end,
  },
}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then
    failures[#failures + 1] = message
  end
end

for _, name in ipairs({
  "get_sql_block",
  "run_query_async",
  "run_sql_block",
  "run_visual_selection",
  "copy_block_as_csv",
  "copy_block_as_json",
  "explain_query",
}) do
  check(type(query[name]) == "function", ("Database query API changed: %s"):format(name))
end

for _, name in ipairs({
  "yank_in_clause",
  "yank_insert_statements",
  "yank_csv",
  "yank_json",
}) do
  check(type(cell[name]) == "function", ("Database cell export API changed: %s"):format(name))
end

local result_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(result_buf, "database-result://runtime/001-users")
vim.api.nvim_set_current_buf(result_buf)
vim.bo[result_buf].filetype = "database_result"
vim.api.nvim_buf_set_lines(result_buf, 0, -1, false, {
  "id | name",
  "---+-------",
  "1  | O'Neil",
})
vim.b[result_buf].original_lines = {
  "id | name",
  "---+-------",
  "1  | O'Neil",
}
vim.b[result_buf].database_result_title = "SELECT_FROM_users"
vim.api.nvim_win_set_cursor(0, { 3, 0 })

local expected_result_maps = {
  ["gz"] = "Inspect full cell value",
  ["K"] = "Inspect full cell value (Hover)",
  ["gW"] = "Toggle fixed column width",
  ["<Tab>"] = "Next Column",
  ["<S-Tab>"] = "Previous Column",
  ["gh"] = "Jump to Header",
  ["yic"] = "Yank full inner cell",
  ["yac"] = "Yank full around cell",
  ["yin"] = "Yank Column as SQL IN Condition",
  [" yI"] = nil,
  [" yi"] = "Yank Column as SQL IN Condition",
  ["yis"] = "Yank Rows as SQL INSERT Statement",
  [" ys"] = "Yank Rows as SQL INSERT Statement",
  [" yc"] = "Yank Rows as CSV",
  [" yj"] = "Yank Rows as JSON",
  [" rc"] = "Yank Rows as CSV",
  [" bd"] = "Delete Result Buffer",
  ["[b"] = "Previous Result Buffer",
  ["]b"] = "Next Result Buffer",
  [" rh"] = "Query Result History",
  [" rx"] = "Clear Query History",
}

local result_maps = {}
for _, map in ipairs(vim.api.nvim_buf_get_keymap(result_buf, "n")) do
  result_maps[map.lhs] = map.desc
end
for lhs, description in pairs(expected_result_maps) do
  if description then
    check(result_maps[lhs] == description, ("database result keymap changed: %s"):format(lhs))
  end
end
check(result_maps[" rq"] == nil, "legacy <leader>rq result deletion keymap should be removed")

local format = require("plugins.database.format")
vim.api.nvim_win_set_cursor(0, { 3, 0 })
format.jump_column("next")
check(vim.api.nvim_win_get_cursor(0)[2] == 5, "Tab should move to the next result column")
format.jump_column("next")
check(
  vim.api.nvim_win_get_cursor(0)[2] == #vim.api.nvim_get_current_line() - 1,
  "Tab from the last column should move to the row's right edge"
)
format.jump_column("prev")
check(vim.api.nvim_win_get_cursor(0)[2] == 5, "Shift-Tab from the right edge should return to the last column")
vim.api.nvim_win_set_cursor(0, { 3, 0 })

cell.yank_in_clause()
check(vim.fn.getreg('"') == "id IN (1)", "SQL IN-clause generation changed")

cell.yank_insert_statements()
check(
  vim.fn.getreg('"') == "INSERT INTO users (id, name) VALUES\n  (1, 'O''Neil');",
  "SQL INSERT generation changed"
)

cell.yank_csv()
check(vim.fn.getreg('"') == "id,name\n1,O'Neil", "database result CSV generation changed")

cell.yank_json()
local json_rows = vim.json.decode(vim.fn.getreg('"'))
check(
  #json_rows == 1 and json_rows[1].id == "1" and json_rows[1].name == "O'Neil",
  "database result JSON generation changed"
)

vim.wo.winfixbuf = false
vim.api.nvim_buf_delete(result_buf, { force = true })

local sql_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(sql_buf, "/tmp/database_runtime.sql")
vim.api.nvim_set_current_buf(sql_buf)
vim.bo[sql_buf].filetype = "sql"

local expected_sql_maps = {
  [" rr"] = "Run SQL Block",
  [" rc"] = "Copy Results as CSV",
  [" rj"] = "Copy Results as JSON",
  [" rp"] = "Explain Performance (Clean)",
  [" rv"] = "Explain Performance (Verbose)",
  [" ro"] = "Open Last Result for this SQL file",
  [" re"] = "Switch Database Environment",
  [" rf"] = "Find & Insert DB Table",
  [" ri"] = "Inspect DB Schema & Tables (View Only)",
  [" rh"] = "Query Result History",
  [" rx"] = "Clear Query History",
  [" rk"] = "Cancel Database Query",
  ["K"] = "Show Table Detail (Hover)",
}

local sql_maps = {}
for _, map in ipairs(vim.api.nvim_buf_get_keymap(sql_buf, "n")) do
  sql_maps[map.lhs] = map.desc
end
for lhs, description in pairs(expected_sql_maps) do
  check(sql_maps[lhs] == description, ("SQL buffer keymap changed: %s"):format(lhs))
end
check(sql_maps[" rs"] == nil, "legacy <leader>rs environment keymap should be removed")

local visual_run
for _, map in ipairs(vim.api.nvim_buf_get_keymap(sql_buf, "v")) do
  if map.lhs == " rr" then visual_run = map end
end
check(visual_run and type(visual_run.callback) == "function", "visual SQL execution should use a Lua callback")
check(visual_run and visual_run.desc == "Run SQL Selection", "visual SQL execution description changed")
check(vim.fn.exists(":DB") == 0, "database tooling should not expose the removed native :DB command")

vim.api.nvim_buf_delete(sql_buf, { force = true })

for _, name in ipairs({
  "run_sql_block",
  "copy_block_as_csv",
  "copy_block_as_json",
}) do
  check(type(database[name]) == "function", ("Database package compatibility API changed: %s"):format(name))
end

if #failures > 0 then
  io.stderr:write(("Database runtime characterization failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Database runtime characterization passed: %d assertions"):format(assertions))
