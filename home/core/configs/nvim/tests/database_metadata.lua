-- Verify proactive schema metadata parsing, cache warming, and stale-request guards.

local failures, assertions = {}, 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local postgres = require("plugins.database.adapters.postgres")
local pg_tables_spec = select(1, postgres.build_tables("postgresql://localhost/app"))
check(
  pg_tables_spec
    and pg_tables_spec.stdin:find("AS can_select", 1, true)
    and not pg_tables_spec.stdin:find("AND (%s*pg_catalog.has_table_privilege"),
  "PostgreSQL table discovery should report SELECT access without filtering out inaccessible relations"
)
local pg_discovered = postgres.parse_tables(table.concat({
  "table_schema,table_name,can_select",
  "public,users,yes",
  "private,hidden,no",
}, "\n"))
check(
  #pg_discovered == 2 and pg_discovered[1].can_select and not pg_discovered[2].can_select,
  "PostgreSQL discovery should retain tables without SELECT access and mark them"
)
local pg_metadata_spec = select(1, postgres.build_metadata("postgresql://localhost/app"))
check(
  pg_metadata_spec
    and pg_metadata_spec.stdin:find("pg_catalog.pg_inherits", 1, true)
    and pg_metadata_spec.stdin:find("%columnstore%", 1, true)
    and pg_metadata_spec.stdin:find("%compressed%", 1, true),
  "PostgreSQL prefetch should exclude Timescale chunks and columnstore relations before loading columns"
)
local pg = postgres.parse_metadata(table.concat({
  "table_schema,table_name,column_name,type,is_nullable,description",
  "public,users,id,bigint,NO,primary key",
  "public,users,email,text,YES,",
  "sales,orders,id,uuid,NO,",
}, "\n"))
check(#pg.tables == 2, "PostgreSQL metadata should deduplicate tables")
check(#pg.columns == 3 and pg.columns[2].detail == "text | nullable", "PostgreSQL metadata columns changed")

local mysql = require("plugins.database.adapters.mysql")
local my = mysql.parse_metadata(table.concat({
  "TABLE_SCHEMA\tTABLE_NAME\tCOLUMN_NAME\tCOLUMN_TYPE\tIS_NULLABLE\tCOLUMN_COMMENT",
  "app\tusers\tid\tbigint\tNO\tprimary key",
  "app\tusers\temail\tvarchar(255)\tYES\t",
}, "\n"))
check(#my.tables == 1, "MySQL metadata should deduplicate tables")
check(#my.columns == 2 and my.columns[2].detail == "varchar(255) | nullable", "MySQL metadata columns changed")

local sqlite = require("plugins.database.adapters.sqlite")
local sq = sqlite.parse_metadata(table.concat({
  "table_schema,table_name,column_name,type,is_nullable,description",
  "main,users,id,INTEGER,NO,",
  "main,users,name,TEXT,YES,",
}, "\n"))
check(#sq.tables == 1 and #sq.columns == 2, "SQLite metadata parsing changed")

local db_url = "postgresql://localhost/app"
require("plugins.database.tables").prime_cache(db_url, pg.tables)
require("plugins.database.columns").prime_cache(db_url, pg.columns)

local bufnr = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(bufnr)
vim.b[bufnr].db = db_url
vim.b[bufnr].db_connection_generation = 1
vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
  "SELECT u.",
  "FROM public.users AS u;",
})
vim.api.nvim_win_set_cursor(0, { 1, 9 })

local table_result
require("plugins.database.tables").new():get_completions({
  bufnr = bufnr,
  line = "FROM public.",
  cursor = { 1, 12 },
}, function(result) table_result = result end)
check(table_result and #table_result.items == 1, "prefetched PostgreSQL tables should complete without another query")

local access_url = "postgresql://localhost/access"
require("plugins.database.tables").prime_cache(access_url, pg_discovered)
vim.b[bufnr].db = access_url
local access_completion
require("plugins.database.tables").new():get_completions({
  bufnr = bufnr,
  line = "FROM ",
  cursor = { 1, 5 },
}, function(result) access_completion = result end)
check(
  access_completion
    and #access_completion.items == 2
    and vim
      .iter(access_completion.items)
      :all(function(item) return item.label ~= "private.hidden" and item.label ~= "private" end),
  "SQL completion should not suggest tables that the current role cannot select"
)
vim.b[bufnr].db = db_url

local column_result
require("plugins.database.columns").new():get_completions({
  bufnr = bufnr,
  line = "SELECT u.",
  cursor = { 1, 9 },
}, function(result) column_result = result end)
check(
  column_result and #column_result.items == 2,
  "prefetched PostgreSQL columns should complete without another query"
)

local shared = require("plugins.database.shared")
local original_fetch = shared.fetch_metadata_async
local original_fidget_progress = package.loaded["fidget.progress"]
local progress_handles = {}
package.loaded["fidget.progress"] = {
  handle = {
    create = function(options)
      local handle = { options = options, reports = {}, finished = false }
      function handle:report(report) self.reports[#self.reports + 1] = report end
      function handle:finish() self.finished = true end
      progress_handles[#progress_handles + 1] = handle
      return handle
    end,
  },
}
local pending
shared.fetch_metadata_async = function(_, _, callback) pending = callback end
local metadata = require("plugins.database.metadata")
metadata.prefetch(db_url, bufnr)
check(vim.b[bufnr].db_metadata_status == "loading" and type(pending) == "function", "prefetch should start immediately")
check(
  progress_handles[1]
    and progress_handles[1].options.title == "DB [app]"
    and progress_handles[1].options.message == "Fetching schema metadata...",
  "prefetch should expose its active profile and loading state through Fidget"
)
pending(pg, { code = 0 })
check(
  vim.b[bufnr].db_metadata_status == "ready"
    and vim.b[bufnr].db_metadata_table_count == 2
    and vim.b[bufnr].db_metadata_column_count == 3,
  "successful prefetch should publish ready metadata counts"
)
check(
  progress_handles[1].finished and progress_handles[1].reports[1].message == "Ready: 2 tables · 3 columns",
  "successful prefetch should finish Fidget with metadata counts"
)

metadata.prefetch(db_url, bufnr)
local stale = pending
metadata.invalidate(bufnr)
stale(pg, { code = 0 })
check(
  vim.b[bufnr].db_metadata_status == nil
    and progress_handles[2].finished
    and progress_handles[2].reports[1].message == "Cancelled",
  "invalidated prefetch should cancel Fidget and reject stale metadata"
)

shared.fetch_metadata_async = original_fetch
package.loaded["fidget.progress"] = original_fidget_progress
vim.api.nvim_buf_delete(bufnr, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Database metadata test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Database metadata test passed: %d assertions"):format(assertions))
