-- Deterministic regression coverage for the engineering backlog changes.

local failures, assertions = {}, 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

-- CORE-001: an in-memory rename must retain unsaved text and modified state.
local files = require("core.files")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local old_path = vim.fs.joinpath(root, "old.txt")
local new_path = vim.fs.joinpath(root, "new.txt")
vim.fn.writefile({ "written" }, old_path)
local source = vim.fn.bufadd(old_path)
vim.fn.bufload(source)
vim.api.nvim_set_current_buf(source)
vim.api.nvim_buf_set_lines(source, 0, -1, false, { "unsaved", "text" })
vim.bo[source].modified = true
local saved_eventignore = vim.o.eventignore
local saved_input = vim.ui.input
vim.ui.input = function(_, callback) callback("new") end
files.rename_current_buffer()
vim.ui.input = saved_input
check(
  (vim.uv.fs_realpath(vim.api.nvim_buf_get_name(source)) or vim.fs.normalize(vim.api.nvim_buf_get_name(source)))
    == (vim.uv.fs_realpath(new_path) or vim.fs.normalize(new_path)),
  "rename should update the buffer name"
)
check(vim.api.nvim_buf_get_lines(source, 0, -1, false)[1] == "unsaved", "rename should retain unsaved text")
check(vim.bo[source].modified, "rename should retain the modified flag")
check(vim.o.eventignore == saved_eventignore, "rename should restore eventignore")
check(vim.uv.fs_stat(new_path) ~= nil and vim.uv.fs_stat(old_path) == nil, "rename should move the disk path")

-- Existing target files and loaded target buffers must be rejected before move.
local conflict_path = vim.fs.joinpath(root, "conflict.txt")
vim.fn.writefile({ "conflict" }, conflict_path)
local before_conflict = vim.api.nvim_buf_get_name(source)
vim.ui.input = function(_, callback) callback("conflict") end
files.rename_current_buffer()
vim.ui.input = saved_input
check(vim.api.nvim_buf_get_name(source) == before_conflict, "existing target should reject rename")
local loaded_path = vim.fs.joinpath(root, "loaded.txt")
vim.fn.writefile({ "loaded" }, loaded_path)
local loaded_buf = vim.fn.bufadd(loaded_path)
vim.fn.bufload(loaded_buf)
vim.api.nvim_set_current_buf(source)
vim.ui.input = function(_, callback) callback("loaded") end
files.rename_current_buffer()
vim.ui.input = saved_input
check(vim.api.nvim_buf_get_name(source) == before_conflict, "loaded target buffer should reject rename")

-- A post-rename failure must roll both the in-memory name and disk path back.
local rollback_path = vim.fs.joinpath(root, "rollback.txt")
vim.ui.input = function(_, callback) callback("rollback") end
files.rename_current_buffer({ after_rename = function() error("post rename failure") end })
vim.ui.input = saved_input
check(vim.api.nvim_buf_get_name(source) == before_conflict, "failed rename should restore buffer name")
check(vim.uv.fs_stat(before_conflict) ~= nil, "failed rename should preserve old path")
check(vim.uv.fs_stat(rollback_path) == nil, "failed rename should remove new path")

-- A named, unsaved buffer with no old disk entry is an in-memory rename. It
-- must not implicitly write/reload and thereby clear the user's modified text.
local virtual_old = vim.fs.joinpath(root, "virtual.txt")
local virtual_new = vim.fs.joinpath(root, "virtual-renamed.txt")
local virtual = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(virtual, virtual_old)
vim.api.nvim_buf_set_lines(virtual, 0, -1, false, { "virtual unsaved" })
vim.bo[virtual].modified = true
local virtual_ok = files.rename_buffer_to(virtual, virtual_new)
local virtual_name = vim.api.nvim_buf_get_name(virtual)
check(
  virtual_ok
    and vim.fs.basename(virtual_name) == "virtual-renamed.txt"
    and (vim.uv.fs_realpath(vim.fs.dirname(virtual_name)) or vim.fs.normalize(vim.fs.dirname(virtual_name)))
      == (vim.uv.fs_realpath(root) or vim.fs.normalize(root)),
  "new scratch path should rename in memory"
)
check(
  vim.api.nvim_buf_get_lines(virtual, 0, -1, false)[1] == "virtual unsaved" and vim.bo[virtual].modified,
  "in-memory rename should preserve unsaved text"
)
check(
  vim.uv.fs_stat(virtual_old) == nil and vim.uv.fs_stat(virtual_new) == nil,
  "in-memory rename should not implicitly write a new file"
)
vim.api.nvim_buf_delete(virtual, { force = true })

-- CORE-001 also covers the vtsls file-rename mapping: a modified TypeScript
-- buffer must be moved without `edit!`/`bdelete!` losing its unsaved text.
local ts_root = vim.fn.tempname()
vim.fn.mkdir(ts_root, "p")
local ts_old = vim.fs.joinpath(ts_root, "source.ts")
local ts_new = vim.fs.joinpath(ts_root, "renamed.ts")
vim.fn.writefile({ "written to disk" }, ts_old)
local ts_buf = vim.fn.bufadd(ts_old)
vim.fn.bufload(ts_buf)
vim.api.nvim_buf_set_lines(ts_buf, 0, -1, false, { "unsaved TypeScript" })
vim.bo[ts_buf].modified = true
local vtsls = require("plugins.lsp.servers.vtsls")
local vtsls_client = {
  request = function(_, _, _, callback) callback(nil, nil) end,
}
local saved_ts_input = vim.ui.input
vim.ui.input = function(_, callback) callback(ts_new) end
vtsls.rename_file(vtsls_client, ts_buf)
vim.ui.input = saved_ts_input
local ts_name = vim.api.nvim_buf_get_name(ts_buf)
check(vim.fs.basename(ts_name) == "renamed.ts", "vtsls rename should retain the source buffer under the new name")
check(
  vim.api.nvim_buf_get_lines(ts_buf, 0, -1, false)[1] == "unsaved TypeScript" and vim.bo[ts_buf].modified,
  "vtsls rename should preserve modified TypeScript text"
)
check(
  vim.uv.fs_stat(ts_new) ~= nil and vim.uv.fs_stat(ts_old) == nil,
  "vtsls rename should move the physical TypeScript path"
)
vim.api.nvim_buf_delete(ts_buf, { force = true })
vim.fn.delete(ts_root, "rf")
vim.api.nvim_buf_delete(loaded_buf, { force = true })
vim.api.nvim_buf_delete(source, { force = true })
vim.fn.delete(root, "rf")

-- DB-004: every password spelling is a secret for file-permission checks.
local uri = require("plugins.database.uri")
for _, value in ipairs({
  "postgresql://u:p@host/db",
  "postgresql://u@host/db?password=secret",
  "postgresql://u@host/db?PASSWORD=secret",
  "postgresql://u@host/db?PaSsWoRd=s%3Aecret&password=other",
}) do
  check(uri.has_inline_password(value), "inline password detector missed " .. value)
end
check(
  not uri.has_inline_password("postgresql://u@host/db?sslmode=require"),
  "password-free profile was classified as secret"
)

local db = require("plugins.database.db")
local permission_path = vim.fn.tempname()
vim.fn.writefile({ "prod=postgresql://u@host/db?PASSWORD=secret" }, permission_path)
vim.uv.fs_chmod(permission_path, 420) -- 0644
check(
  not db.profile_file_is_secure(permission_path, "postgresql://u@host/db?PASSWORD=secret"),
  "insecure uppercase password profile should be rejected"
)
vim.uv.fs_chmod(permission_path, 384) -- 0600
check(
  db.profile_file_is_secure(permission_path, "postgresql://u@host/db?PASSWORD=secret"),
  "private uppercase password profile should be accepted"
)
vim.fn.delete(permission_path)

-- DB-001: an older callback cannot replace the latest requested profile.
local runner = require("plugins.database.runner")
local original_run = runner.run
local callbacks = {}
runner.run = function(_, _, callback)
  callbacks[#callbacks + 1] = callback
  return { kill = function() end }
end
local original_lsp_start = vim.lsp.start
vim.lsp.start = function() end
local metadata = require("plugins.database.metadata")
local original_metadata_prefetch = metadata.prefetch
local prefetched_urls = {}
metadata.prefetch = function(db_url) prefetched_urls[#prefetched_urls + 1] = db_url end
local connection_buf = vim.api.nvim_create_buf(false, true)
vim.b[connection_buf].db_connection_status = "connecting"
db.test_connection_async("sqlite:///tmp/profile-a.db", connection_buf, "A")
db.test_connection_async("sqlite:///tmp/profile-b.db", connection_buf, "B")
callbacks[1]({ code = 0, stdout = "ok", stderr = "" })
check(vim.b[connection_buf].db == nil, "stale connection success should not activate profile A")
callbacks[2]({ code = 0, stdout = "ok", stderr = "" })
check(vim.b[connection_buf].db == "sqlite:///tmp/profile-b.db", "latest connection should activate profile B")
check(prefetched_urls[1] == "sqlite:///tmp/profile-b.db", "active connection should prefetch its metadata")
db.test_connection_async("sqlite:///tmp/profile-d.db", connection_buf, "D")
db.test_connection_async("sqlite:///tmp/profile-e.db", connection_buf, "E")
callbacks[4]({ code = 0, stdout = "ok", stderr = "" })
callbacks[3]({ code = 1, stdout = "", stderr = "late failure" })
check(vim.b[connection_buf].db == "sqlite:///tmp/profile-e.db", "stale connection failure should not clear profile E")
check(prefetched_urls[2] == "sqlite:///tmp/profile-e.db", "new active profile should start a new metadata prefetch")
db.test_connection_async("sqlite:///tmp/profile-c.db", connection_buf, "C")
local status_before_cancel = vim.b[connection_buf].db_connection_status
callbacks[5]({ code = 143, cancelled = true, stderr = "killed" })
check(vim.b[connection_buf].db_connection_status == status_before_cancel, "cancelled probe should be neutral")
vim.api.nvim_buf_delete(connection_buf, { force = true })
runner.run = original_run
vim.lsp.start = original_lsp_start
metadata.prefetch = original_metadata_prefetch

-- DB-002/DB-003: source ownership must fail closed when the source window or
-- cursor context changes while metadata is in flight.
local source_bound = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(source_bound, vim.fn.tempname() .. ".sql")
vim.bo[source_bound].filetype = "sql"
vim.api.nvim_buf_set_lines(source_bound, 0, -1, false, { "SELECT users" })
vim.b[source_bound].db = "sqlite:///tmp/source.db"
vim.api.nvim_set_current_buf(source_bound)
local source_win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_cursor(source_win, { 1, 1 })
local picker_test = require("plugins.database.picker")._test
local captured = picker_test.capture_source(source_bound, source_win, vim.b[source_bound].db)
check(picker_test.source_is_current(captured), "table picker should accept its original source context")
local other = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(source_win, other)
check(not picker_test.source_is_current(captured), "table picker should reject a switched source window")
vim.api.nvim_win_set_buf(source_win, source_bound)
vim.b[source_bound].db = "sqlite:///tmp/switched-profile.db"
check(not picker_test.source_is_current(captured), "table picker should reject a switched connection profile")
vim.b[source_bound].db = "sqlite:///tmp/source.db"
local hover_test = require("plugins.database.hover")._test
local hover_request = {
  active = true,
  buf = source_bound,
  win = source_win,
  cursor = vim.api.nvim_win_get_cursor(source_win),
  db_url = vim.b[source_bound].db,
  generation = 0,
}
check(hover_test.request_is_current(hover_request), "table hover should accept its original cursor context")
vim.api.nvim_win_set_cursor(source_win, { 1, 2 })
check(not hover_test.request_is_current(hover_request), "table hover should reject a moved cursor")
vim.api.nvim_win_set_cursor(source_win, { 1, 1 })
vim.api.nvim_buf_delete(source_bound, { force = true })
check(not picker_test.source_is_current(captured), "table picker should reject a deleted source buffer")
check(not hover_test.request_is_current(hover_request), "table hover should reject a deleted source buffer")
vim.api.nvim_buf_delete(other, { force = true })

-- P0 execution boundary: a delayed production confirmation must not run a
-- captured query/export/EXPLAIN after its source profile or buffer changes.
local query_module = require("plugins.database.query")
local explain_module = require("plugins.database.explain")
local export_module = require("plugins.database.export")
local original_runner_run = runner.run
local original_ui_input = vim.ui.input
local execution_calls = 0
runner.run = function()
  execution_calls = execution_calls + 1
  return nil
end
local pending_confirmation
vim.ui.input = function(_, callback) pending_confirmation = callback end

local function new_execution_source(name)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, vim.fn.tempname() .. "-" .. name .. ".sql")
  vim.bo[bufnr].filetype = "sql"
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "SELECT 1;" })
  vim.b[bufnr].db = "postgresql://localhost/app"
  vim.b[bufnr].db_profile = "production"
  return bufnr
end

local query_source = new_execution_source("query")
query_module.run_query_async(vim.b[query_source].db, "SELECT 1;", query_source, "delayed")
db.invalidate_connection(query_source)
pending_confirmation("yes")
check(execution_calls == 0, "delayed query confirmation should reject a switched connection")
vim.api.nvim_buf_delete(query_source, { force = true })

local explain_source = new_execution_source("explain")
local explain_flash = 0
explain_module.run(false, function() return 1, 1, { "SELECT 1;" } end, function() explain_flash = explain_flash + 1 end)
vim.b[explain_source].db = nil
pending_confirmation("yes")
check(
  execution_calls == 0 and explain_flash == 0,
  "delayed EXPLAIN confirmation should reject a cleared source connection"
)
vim.api.nvim_buf_delete(explain_source, { force = true })

local export_source = new_execution_source("export")
vim.api.nvim_set_current_buf(export_source)
export_module.copy_block_as_csv(function() return 1, 1, { "SELECT 1;" } end)
vim.api.nvim_buf_delete(export_source, { force = true })
pending_confirmation("yes")
check(execution_calls == 0, "delayed export confirmation should reject a deleted source buffer")

vim.ui.input = original_ui_input
runner.run = original_runner_run

-- Database connection changes must wait for query/export/EXPLAIN children to
-- exit, including jobs whose SIGTERM has already been requested. Tracking is
-- removed only by the runner's process-exit callback.
local jobs = require("plugins.database.jobs")
local switch_root = vim.fn.tempname()
vim.fn.mkdir(switch_root, "p")
local switch_db_file = vim.fs.joinpath(switch_root, ".db")
vim.fn.writefile({
  "dev=sqlite:///tmp/switch-dev.db",
  "prod=sqlite:///tmp/switch-prod.db",
}, switch_db_file)
local switch_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(switch_buf, vim.fs.joinpath(switch_root, "query.sql"))
vim.bo[switch_buf].filetype = "sql"
vim.api.nvim_buf_set_lines(switch_buf, 0, -1, false, { "SELECT 1;" })
vim.b[switch_buf].db = "sqlite:///tmp/switch-dev.db"
vim.b[switch_buf].db_profile = "dev"
vim.b[switch_buf].db_file_path = switch_db_file
vim.api.nvim_set_current_buf(switch_buf)
local saved_select = vim.ui.select
local saved_test_connection = db.test_connection_async
local pending_profile_choice
local switch_probe_calls = 0
vim.ui.select = function(_, _, callback) pending_profile_choice = callback end
db.test_connection_async = function() switch_probe_calls = switch_probe_calls + 1 end

local function fake_job()
  return {
    kill_calls = 0,
    kill = function(self) self.kill_calls = self.kill_calls + 1 end,
  }
end

local active_job = fake_job()
jobs.track(switch_buf, active_job, "query")
check(not db.can_change_connection(switch_buf, false), "active query should block connection changes")
db.switch_connection()
check(
  pending_profile_choice == nil and vim.b[switch_buf].db_profile == "dev",
  "active query should block the profile picker"
)
jobs.kill_for_buf(switch_buf, "query")
check(
  active_job.kill_calls == 1 and jobs.has_for_buf(switch_buf, { "query" }),
  "cancelled query should remain tracked until exit"
)
local generation_before_disconnect = db.connection_generation(switch_buf)
check(
  db.disconnect(switch_buf) == false and db.connection_generation(switch_buf) == generation_before_disconnect,
  "disconnect should wait for a cancelled child to exit"
)
db.switch_connection()
check(pending_profile_choice == nil, "cancellation drain should keep profile switching blocked")
jobs.untrack(switch_buf, active_job, "query")
check(db.can_change_connection(switch_buf, false), "all interactive jobs should be idle after the exit callback")

for _, scope in ipairs({ "export", "explain" }) do
  local job = fake_job()
  jobs.track(switch_buf, job, scope)
  check(not db.can_change_connection(switch_buf, false), scope .. " should block connection changes")
  jobs.kill_for_buf(switch_buf, scope)
  check(jobs.has_for_buf(switch_buf, { scope }), scope .. " cancellation should remain busy until exit")
  jobs.untrack(switch_buf, job, scope)
end
check(db.can_change_connection(switch_buf, false), "all interactive jobs fully exited should allow connection changes")

local saved_system_for_job = vim.system
local saved_schedule_wrap_for_job = vim.schedule_wrap
local saved_new_timer_for_job = vim.uv.new_timer
local timer_handles = {}
local function fake_timer()
  local handle = { started = false, stopped = false, closed = false, callback = nil }
  function handle:start(_, _, callback)
    self.started = true
    self.callback = callback
  end
  function handle:stop() self.stopped = true end
  function handle:close() self.closed = true end
  function handle:is_closing() return self.closed end
  return handle
end
vim.uv.new_timer = function()
  local handle = fake_timer()
  timer_handles[#timer_handles + 1] = handle
  return handle
end
local job_exit_callback
local job_processes = {}
vim.schedule_wrap = function(callback) return callback end
vim.system = function(_, _, callback)
  local process = { signals = {} }
  function process:kill(signal) self.signals[#self.signals + 1] = signal end
  job_processes[#job_processes + 1] = process
  job_exit_callback = callback
  return process
end
local graceful_job = runner.run(
  { cmd = { "sh", "-c", "true" } },
  { bufnr = switch_buf, scope = "query" },
  function() end
)
check(graceful_job and jobs.has_for_buf(switch_buf, { "query" }), "runner should track a live interactive child")
jobs.kill_for_buf(switch_buf, "query")
check(
  job_processes[1].signals[1] == 15 and timer_handles[1].started,
  "runner cancellation should request SIGTERM and arm escalation"
)
job_exit_callback({ code = 143, stdout = "", stderr = "" })
check(
  not jobs.has_for_buf(switch_buf, { "query" }) and timer_handles[1].closed,
  "graceful runner exit should untrack and close escalation"
)
local forced_job = runner.run({ cmd = { "sh", "-c", "true" } }, { bufnr = switch_buf, scope = "query" }, function() end)
check(forced_job and jobs.has_for_buf(switch_buf, { "query" }), "runner should track a second live child")
jobs.kill_for_buf(switch_buf, "query")
timer_handles[2].callback()
check(
  job_processes[2].signals[1] == 15 and job_processes[2].signals[2] == 9,
  "runner should escalate a stuck cancellation to SIGKILL"
)
check(jobs.has_for_buf(switch_buf, { "query" }), "forced cancellation should remain busy until the exit callback")
job_exit_callback({ code = 137, stdout = "", stderr = "" })
check(
  not jobs.has_for_buf(switch_buf, { "query" }) and timer_handles[2].closed,
  "forced runner exit should untrack after SIGKILL"
)

-- Explicit picker metadata must have a user-priority single-flight scope: four
-- background completion requests cannot starve it, while a repeated picker
-- keypress is rejected until the first picker scan exits.
local background_metadata = {}
for _ = 1, 4 do
  local job = fake_job()
  background_metadata[#background_metadata + 1] = job
  jobs.track(switch_buf, job, "metadata")
end
local picker_metadata_result
local picker_metadata_job = runner.run(
  { cmd = { "sh", "-c", "true" } },
  { bufnr = switch_buf, scope = "metadata_picker" },
  function(result) picker_metadata_result = result end
)
check(
  picker_metadata_job and jobs.has_for_buf(switch_buf, { "metadata_picker" }),
  "explicit table metadata should not be starved by background completion metadata"
)
local duplicate_metadata_result
local duplicate_metadata_job = runner.run(
  { cmd = { "sh", "-c", "true" } },
  { bufnr = switch_buf, scope = "metadata_picker" },
  function(result) duplicate_metadata_result = result end
)
check(
  duplicate_metadata_job == nil and duplicate_metadata_result and duplicate_metadata_result.busy,
  "table metadata picker should remain single-flight"
)
job_exit_callback({ code = 0, stdout = "", stderr = "" })
check(
  picker_metadata_result and not jobs.has_for_buf(switch_buf, { "metadata_picker" }),
  "table metadata picker should untrack on process exit"
)
for _, job in ipairs(background_metadata) do
  jobs.untrack(switch_buf, job, "metadata")
end
vim.system = saved_system_for_job
vim.schedule_wrap = saved_schedule_wrap_for_job
vim.uv.new_timer = saved_new_timer_for_job

db.switch_connection()
check(type(pending_profile_choice) == "function", "idle profile switch should open its selection callback")
pending_profile_choice("prod")
check(
  vim.b[switch_buf].db_profile == "prod" and switch_probe_calls == 1,
  "idle profile switch should update profile and probe it"
)

-- The callback must also fail closed if the source window changes while the
-- selection UI is open.
vim.b[switch_buf].db = "sqlite:///tmp/switch-prod.db"
vim.ui.select = function(_, _, callback) pending_profile_choice = callback end
db.switch_connection()
local switched_away = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(switched_away)
pending_profile_choice("dev")
check(vim.b[switch_buf].db_profile == "prod", "profile callback should reject a switched source buffer")
vim.api.nvim_set_current_buf(switch_buf)
vim.api.nvim_buf_delete(switched_away, { force = true })
vim.ui.select = saved_select
db.test_connection_async = saved_test_connection
vim.api.nvim_buf_delete(switch_buf, { force = true })
vim.fn.delete(switch_root, "rf")

-- DB-005: completion generations reject an older response for the same source.
local completion_buf = vim.api.nvim_create_buf(false, true)
vim.b[completion_buf].db = "sqlite:///tmp/completion.db"
local column_test = require("plugins.database.columns")._test
local first_completion = column_test.next_request(completion_buf)
local second_completion = column_test.next_request(completion_buf)
check(
  not column_test.request_is_current(completion_buf, vim.b[completion_buf].db, 0, first_completion),
  "old column response should be stale"
)
check(
  column_test.request_is_current(completion_buf, vim.b[completion_buf].db, 0, second_completion),
  "latest column response should remain current"
)
vim.api.nvim_buf_delete(completion_buf, { force = true })

local shared = require("plugins.database.shared")
local original_fetch_tables = shared.fetch_tables_async
local original_fetch_columns = shared.fetch_columns_async
local original_resolve_alias = shared.resolve_alias_in_buf
local table_callbacks, column_callbacks = {}, {}
shared.fetch_tables_async = function(_, _, callback) table_callbacks[#table_callbacks + 1] = callback end
shared.fetch_columns_async = function(_, _, _, callback) column_callbacks[#column_callbacks + 1] = callback end
shared.resolve_alias_in_buf = function() return "users" end

local table_buf = vim.api.nvim_create_buf(false, true)
vim.b[table_buf].db = "sqlite:///tmp/backlog-tables-a.db"
local table_source = require("plugins.database.tables").new()
local table_results = {}
local function record_table(result) table_results[#table_results + 1] = { called = true, result = result } end
table_source:get_completions({ bufnr = table_buf, line = "", cursor = { 1, 0 } }, record_table)
table_source:get_completions({ bufnr = table_buf, line = "", cursor = { 1, 0 } }, record_table)
table_callbacks[1]({ { schema = "main", name = "users" } })
check(#table_results == 0, "stale table metadata should not invoke the completion callback")
table_callbacks[2]({ { schema = "main", name = "users" } })
check(
  table_results[1] and table_results[1].result and #table_results[1].result.items == 1,
  "current table metadata should publish completion items"
)

vim.b[table_buf].db = "sqlite:///tmp/backlog-tables-b.db"
table_source:get_completions({ bufnr = table_buf, line = "", cursor = { 1, 0 } }, record_table)
vim.b[table_buf].db = "sqlite:///tmp/backlog-tables-c.db"
table_callbacks[3]({ { schema = "main", name = "users" } })
check(#table_results == 1, "switched-profile table metadata should not invoke the completion callback")
vim.api.nvim_buf_delete(table_buf, { force = true })

local column_buf = vim.api.nvim_create_buf(false, true)
vim.b[column_buf].db = "sqlite:///tmp/backlog-columns-a.db"
local column_source = require("plugins.database.columns").new()
local column_results = {}
local function record_column(result) column_results[#column_results + 1] = { called = true, result = result } end
column_source:get_completions({ bufnr = column_buf, line = "users.", cursor = { 1, 6 } }, record_column)
vim.b[column_buf].db = "sqlite:///tmp/backlog-columns-b.db"
local deleted_column = column_buf
vim.api.nvim_buf_delete(deleted_column, { force = true })
check(
  pcall(column_callbacks[1], { { col = "id", detail = "integer" } }),
  "deleted-buffer metadata response should not throw"
)
check(#column_results == 0, "deleted-buffer column metadata should not invoke the completion callback")
shared.fetch_tables_async = original_fetch_tables
shared.fetch_columns_async = original_fetch_columns
shared.resolve_alias_in_buf = original_resolve_alias

-- Manual table browsing must show progress and distinguish a transient load
-- failure from a genuinely empty database.
local picker_module = require("plugins.database.picker")
local picker_progress_handles = {}
local saved_fidget_progress = package.loaded["fidget.progress"]
package.loaded["fidget.progress"] = {
  handle = {
    create = function(options)
      local handle = { options = options, message = options.message, finished = false }
      function handle:finish() self.finished = true end
      picker_progress_handles[#picker_progress_handles + 1] = handle
      return handle
    end,
  },
}
local notify_module = require("core.notify")
local saved_notify = notify_module.notify
local picker_notifications = {}
notify_module.notify = function(key, detail)
  picker_notifications[#picker_notifications + 1] = { key = key, detail = detail }
end
local picker_load_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(picker_load_buf, vim.fn.tempname() .. "-picker-load.sql")
vim.b[picker_load_buf].db = "sqlite:///tmp/picker-load.db"
vim.b[picker_load_buf].db_service = "picker-test"
vim.api.nvim_win_set_buf(0, picker_load_buf)

local picker_fetch_scope
shared.fetch_tables_async = function(_, _, options, callback)
  picker_fetch_scope = options and options.scope
  callback(nil, { code = -1, busy = true, stderr = "metadata busy" })
end
picker_module.browse_tables()
check(picker_fetch_scope == "metadata_picker", "manual table browsing should use its user-priority metadata scope")
check(
  picker_progress_handles[1]
    and picker_progress_handles[1].options.message == "Loading database tables..."
    and picker_progress_handles[1].message == "Already loading",
  "manual table browsing should expose its loading and busy states through Fidget"
)
check(
  picker_notifications[1] and picker_notifications[1].key == "db_metadata_busy",
  "a busy metadata process must not be reported as an empty database"
)

shared.fetch_tables_async = function(_, _, _, callback) callback({}, { code = 0, stdout = "" }) end
picker_module.browse_tables()
check(
  picker_notifications[2] and picker_notifications[2].key == "db_no_tables",
  "a successful empty metadata result should retain the no-tables message"
)
check(
  picker_progress_handles[2] and picker_progress_handles[2].message == "Done: no tables",
  "an empty database should finish metadata progress explicitly"
)

local snacks_module = require("snacks")
local saved_snacks_picker = snacks_module.picker
local saved_defer_fn = vim.defer_fn
local deferred_callbacks = {}
vim.defer_fn = function(callback) deferred_callbacks[#deferred_callbacks + 1] = callback end
local picker_options
snacks_module.picker = function(options) picker_options = options end
shared.fetch_tables_async = function(_, _, _, callback)
  callback({
    { schema = "sales", name = "alpha" },
    { schema = "sales", name = "beta" },
    { schema = "sales", name = "gamma" },
    { schema = "sales", name = "restricted", can_select = false },
  }, { code = 0 })
end
local column_requests = {}
shared.fetch_columns_async = function(_, table_name, preview_buf, options, callback)
  column_requests[#column_requests + 1] = {
    table = table_name,
    buf = preview_buf,
    scope = options and options.scope,
    callback = callback,
  }
end
picker_module.browse_tables()
check(picker_options and #picker_options.items == 4, "table metadata success should open the picker")
local restricted_item = picker_options.items[4]
local restricted_chunks = picker_options.format(restricted_item, {})
check(
  restricted_item.tbl_name == "sales.restricted"
    and vim.iter(restricted_chunks):any(function(chunk) return chunk[1]:find("[no SELECT]", 1, true) ~= nil end),
  "the picker should show PostgreSQL tables without SELECT access and mark them"
)

-- Ignore the progress-handle finish callback; subsequent callbacks belong to
-- the debounced preview queue.
deferred_callbacks = {}
local preview_buf = vim.api.nvim_create_buf(false, true)
picker_options.preview({ buf = preview_buf, item = restricted_item })
check(
  vim.api.nvim_buf_get_lines(preview_buf, 0, 2, false)[2]
      == "-- This connection has no SELECT access to this table or schema."
    and #column_requests == 0,
  "a restricted table should explain its access status without requesting columns"
)
local function drain_deferred()
  local queued = deferred_callbacks
  deferred_callbacks = {}
  for _, callback in ipairs(queued) do
    callback()
  end
end
for index = 1, 3 do
  picker_options.preview({ buf = preview_buf, item = picker_options.items[index] })
end
drain_deferred()
check(
  #column_requests == 1
    and column_requests[1].table == "sales.gamma"
    and column_requests[1].scope == "metadata_picker_preview",
  "rapid picker navigation should debounce to only the latest table"
)

picker_options.preview({ buf = preview_buf, item = picker_options.items[1] })
picker_options.preview({ buf = preview_buf, item = picker_options.items[2] })
drain_deferred()
check(#column_requests == 1, "a running column preview should coalesce newer selections")
column_requests[1].callback({ { col = "id", detail = "integer", desc = "" } })
drain_deferred()
check(
  #column_requests == 2 and column_requests[2].table == "sales.beta",
  "column preview completion should load only the newest pending selection"
)
column_requests[2].callback({ { col = "id", detail = "integer", desc = "" } })
check(
  vim.api.nvim_buf_get_lines(preview_buf, 0, 1, false)[1] == "-- Table Schema: sales.beta",
  "an older column response must not replace the selected table preview"
)

picker_options.preview({ buf = preview_buf, item = picker_options.items[3] })
drain_deferred()
local query_module = require("plugins.database.query")
local saved_run_query = query_module.run_query_async
local restricted_queries = 0
query_module.run_query_async = function() restricted_queries = restricted_queries + 1 end
picker_options.confirm({ close = function() end }, restricted_item)
snacks_module.picker = saved_snacks_picker
vim.wait(
  100,
  function()
    return picker_notifications[#picker_notifications]
      and picker_notifications[#picker_notifications].key == "db_table_no_select"
  end
)
check(
  restricted_queries == 0
    and picker_notifications[#picker_notifications]
    and picker_notifications[#picker_notifications].key == "db_table_no_select",
  "confirming a restricted table in view-only mode should explain access without sending SELECT"
)
query_module.run_query_async = saved_run_query
local jobs_module = require("plugins.database.jobs")
local saved_kill_for_buf = jobs_module.kill_for_buf
local killed_preview_buf, killed_preview_scope
jobs_module.kill_for_buf = function(buf, scope)
  killed_preview_buf, killed_preview_scope = buf, scope
  return 1
end
picker_options.on_close()
check(
  killed_preview_buf == preview_buf and killed_preview_scope == "metadata_picker_preview",
  "closing the table picker should cancel its active column metadata process"
)
jobs_module.kill_for_buf = saved_kill_for_buf

vim.defer_fn = saved_defer_fn
snacks_module.picker = saved_snacks_picker
vim.api.nvim_buf_delete(preview_buf, { force = true })

shared.fetch_tables_async = original_fetch_tables
shared.fetch_columns_async = original_fetch_columns
notify_module.notify = saved_notify
package.loaded["fidget.progress"] = saved_fidget_progress
vim.api.nvim_buf_delete(picker_load_buf, { force = true })

-- DB-003: toggling a completed table hover must close its owned float and
-- permit a fresh show, proving request identity is not stored as a copied b:
-- table value.
local hover_shared = require("plugins.database.shared")
local saved_hover_columns = hover_shared.fetch_columns_async
hover_shared.fetch_columns_async = function(_, _, _, callback) callback({ { col = "id", detail = "integer" } }) end
local hover_toggle_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(hover_toggle_buf, vim.fn.tempname() .. ".sql")
vim.bo[hover_toggle_buf].filetype = "sql"
vim.api.nvim_buf_set_lines(hover_toggle_buf, 0, -1, false, { "users" })
vim.b[hover_toggle_buf].db = "sqlite:///tmp/hover-toggle.db"
vim.api.nvim_set_current_buf(hover_toggle_buf)
vim.api.nvim_win_set_cursor(0, { 1, 0 })
local hover_module = require("plugins.database.hover")
hover_module.show_table_detail()
local first_hover_request = hover_test.current_request(hover_toggle_buf)
local first_hover_win = first_hover_request and first_hover_request.float_win
check(
  first_hover_request and first_hover_win and vim.api.nvim_win_is_valid(first_hover_win),
  "table hover should show an owned float"
)
hover_module.show_table_detail()
check(
  hover_test.current_request(hover_toggle_buf) == nil,
  "second table-hover invocation should close the active request"
)
check(
  not (first_hover_win and vim.api.nvim_win_is_valid(first_hover_win)),
  "closing table hover should close its float"
)
hover_module.show_table_detail()
local second_hover_request = hover_test.current_request(hover_toggle_buf)
check(
  second_hover_request and second_hover_request.float_win and vim.api.nvim_win_is_valid(second_hover_request.float_win),
  "table hover should show again after toggle-close"
)
local second_hover_win = second_hover_request and second_hover_request.float_win
check(require("core.hover").close(), "shared hover close should recognize a table-detail float")
check(hover_test.current_request(hover_toggle_buf) == nil, "shared hover close should clear table request state")
check(
  not (second_hover_win and vim.api.nvim_win_is_valid(second_hover_win)),
  "shared hover close should close the table float"
)
vim.api.nvim_buf_delete(hover_toggle_buf, { force = true })

local hover_scroll_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(hover_scroll_buf, vim.fn.tempname() .. ".sql")
vim.bo[hover_scroll_buf].filetype = "sql"
local scroll_lines = {}
for index = 1, 30 do
  scroll_lines[index] = index == 15 and "users" or "padding"
end
vim.api.nvim_buf_set_lines(hover_scroll_buf, 0, -1, false, scroll_lines)
vim.b[hover_scroll_buf].db = "sqlite:///tmp/hover-scroll.db"
vim.api.nvim_win_set_buf(0, hover_scroll_buf)
vim.api.nvim_win_set_cursor(0, { 15, 0 })
vim.fn.winrestview({ topline = 10 })
hover_module.show_table_detail()
local scroll_request = hover_test.current_request(hover_scroll_buf)
local scroll_config = scroll_request and vim.api.nvim_win_get_config(scroll_request.float_win)
check(
  scroll_config and scroll_config.relative == "win" and scroll_config.row < 10,
  "table hover float should use a window-relative screen row after scrolling"
)
if scroll_request then hover_test.close_request(scroll_request) end
vim.api.nvim_buf_delete(hover_scroll_buf, { force = true })
hover_shared.fetch_columns_async = saved_hover_columns

local picker_insert_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(picker_insert_buf, 0, -1, false, { "abc" })
vim.b[picker_insert_buf].db = "sqlite:///tmp/picker-insert.db"
local picker_insert_win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(picker_insert_win, picker_insert_buf)
vim.api.nvim_win_set_cursor(picker_insert_win, { 1, 2 }) -- character `c`
local insert_source = picker_test.capture_source(picker_insert_buf, picker_insert_win, vim.b[picker_insert_buf].db)
local insert_row, insert_col = picker_test.source_insert_position(insert_source)
vim.api.nvim_buf_set_text(picker_insert_buf, insert_row, insert_col, insert_row, insert_col, { "TABLE" })
check(
  vim.api.nvim_buf_get_lines(picker_insert_buf, 0, 1, false)[1] == "abcTABLE",
  "table picker should preserve characterwise after-cursor insertion"
)
vim.api.nvim_buf_delete(picker_insert_buf, { force = true })

-- PORT-001: process inspection exposes an intentional tri-state result.
local close_guard = require("core.workspace_tab_close")
local inspection_state = close_guard.inspect_terminal_job(-1)
check(
  inspection_state == "active-child" or inspection_state == "idle-shell" or inspection_state == "inspection-unavailable",
  "terminal inspection should expose a documented tri-state result"
)
local original_executable = vim.fn.executable
local original_jobinfo = vim.fn.jobinfo
local original_jobpid = vim.fn.jobpid
local original_system = vim.system
vim.fn.jobinfo = function() return { cmd = { "/bin/zsh" } } end
vim.fn.jobpid = function() return 4242 end
vim.fn.executable = function(command)
  return (command == "ps" or command == "pgrep") and 1 or original_executable(command)
end
vim.system = function(command)
  return {
    wait = function()
      return { code = command[1] == "pgrep" and 1 or 0, stdout = command[1] == "ps" and "/bin/zsh\n" or "" }
    end,
  }
end
check(close_guard.inspect_terminal_job(4242) == "idle-shell", "portable inspection should classify an idle shell")
vim.fn.jobinfo = function() return { cmd = { "/bin/zsh", "-c", "work" } } end
check(
  close_guard.inspect_terminal_job(4242) == "active-child",
  "portable inspection should classify an explicit child command"
)
vim.fn.executable = function() return 0 end
vim.fn.jobinfo = function() return { cmd = { "/bin/zsh" } } end
check(
  close_guard.inspect_terminal_job(4242) == "inspection-unavailable",
  "portable inspection should expose denied capabilities"
)
vim.fn.executable = original_executable
vim.fn.jobinfo = original_jobinfo
vim.fn.jobpid = original_jobpid
vim.system = original_system

local terminal_test = close_guard._test
check(
  terminal_test.windows_snapshot_state('{"Name":"pwsh.exe","ChildCount":0}') == "idle-shell",
  "Windows inspection should classify an idle PowerShell process"
)
check(
  terminal_test.windows_snapshot_state('{"Name":"cmd.exe","ChildCount":2}') == "active-child",
  "Windows inspection should classify a shell with child processes as active"
)
check(
  terminal_test.windows_snapshot_state('{"Name":"node.exe","ChildCount":0}') == "active-child",
  "Windows inspection should classify a non-shell terminal process as active"
)
check(
  terminal_test.windows_snapshot_state("not-json") == "inspection-unavailable",
  "Windows inspection should fail closed on malformed CIM output"
)
vim.fn.executable = function(command) return command == "powershell" and 1 or 0 end
local windows_command = terminal_test.windows_process_command(4242)
vim.fn.executable = original_executable
check(
  windows_command
    and windows_command[1] == "powershell"
    and windows_command[#windows_command]:find("ProcessId = 4242", 1, true) ~= nil
    and windows_command[#windows_command]:find("ParentProcessId = 4242", 1, true) ~= nil,
  "Windows inspection should query the exact terminal PID and its direct children through PowerShell"
)

-- KULALA-001/PERF-001: endpoint identity is derived from the active request,
-- not from an all-host schema merge.
local endpoint_buf = vim.api.nvim_create_buf(false, true)
vim.bo[endpoint_buf].filetype = "http"
vim.api.nvim_buf_set_lines(endpoint_buf, 0, -1, false, {
  "### A",
  "GRAPHQL https://Host-A.example/graphql HTTP/1.1",
  "",
  "query A { __typename }",
  "### B",
  "GRAPHQL https://Host-B.example/graphql HTTP/1.1",
  "",
  "query B { __typename }",
})
vim.api.nvim_set_current_buf(endpoint_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
check(
  require("plugins.kulala.graphql").resolve_endpoint(endpoint_buf) == "host-a.example",
  "GraphQL cache should resolve endpoint host"
)
vim.api.nvim_win_set_cursor(0, { 6, 0 })
check(
  require("plugins.kulala.graphql").resolve_endpoint(endpoint_buf) == "host-b.example",
  "GraphQL cache should follow the active request block"
)
vim.api.nvim_buf_delete(endpoint_buf, { force = true })

-- CORE-002 and LSP-001 helper contracts.
local autocmds = require("core.autocmds")
local lifecycle_before = autocmds._test.state()
autocmds.schedule_orphan_exit()
local lifecycle_pending = autocmds._test.state()
autocmds._test.cancel_pending_exit()
check(
  lifecycle_pending.generation > lifecycle_before.generation,
  "last-UI cleanup should use a reconnect-cancellable generation"
)
check(
  not autocmds._test.can_clean_exit(lifecycle_pending.generation),
  "a reconnect should invalidate pending orphan cleanup"
)
local modified_path = vim.fn.tempname() .. ".txt"
vim.fn.writefile({ "modified" }, modified_path)
local modified = vim.fn.bufadd(modified_path)
vim.fn.bufload(modified)
vim.bo[modified].modified = true
check(autocmds.has_modified_buffers(), "modified hidden buffers should block orphan cleanup")
vim.bo[modified].modified = false
vim.api.nvim_buf_delete(modified, { force = true })
vim.fn.delete(modified_path)

local attach = require("plugins.lsp.attach")
local original_conform = package.loaded.conform
package.loaded.conform = { list_formatters = function() return { { available = true } } end }
local client = { server_capabilities = { documentFormattingProvider = true, documentRangeFormattingProvider = true } }
check(attach.disable_formatting_if_conform(client, 0), "formatter availability should be detected")
check(
  client.server_capabilities.documentFormattingProvider,
  "shared client formatting capability must remain immutable"
)
local format_options
package.loaded.conform.format = function(options) format_options = options end
attach.format_buffer(42, { async = false })
check(
  format_options and format_options.bufnr == 42 and format_options.lsp_format == "never",
  "Conform should win per-buffer when a formatter is available"
)
package.loaded.conform.list_formatters = function() return { { available = false } } end
attach.format_buffer(43, { async = false })
check(
  format_options and format_options.bufnr == 43 and format_options.lsp_format == "fallback",
  "LSP fallback should remain available per-buffer"
)
package.loaded.conform = original_conform

local search = require("core.graphql_search")
local parsed = search.parse_vimgrep("path:with spaces/schema.graphql:12:4:type Example {")
check(
  parsed and parsed.filename == "path:with spaces/schema.graphql",
  "GraphQL search should parse colons/spaces in paths"
)
check(search.definition_pattern("foo+bar"):find("foo\\+bar", 1, true) ~= nil, "GraphQL symbols should be regex-escaped")
local grep_command = search._test.build_command("grep", { literal = true, word = true }, "foo+bar")
check(
  vim.tbl_contains(grep_command, "-F")
    and vim.tbl_contains(grep_command, "-w")
    and not vim.tbl_contains(grep_command, "-E"),
  "grep fallback should preserve literal and word search semantics"
)
local search_root = vim.fn.tempname()
local search_nested = vim.fs.joinpath(search_root, "nested")
local search_schema = vim.fs.joinpath(search_root, "schema.graphql")
vim.fn.mkdir(vim.fs.joinpath(search_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(search_root, ".git", "HEAD"))
vim.fn.mkdir(search_nested, "p")
vim.fn.writefile({ "type SiblingSchema { id: ID }" }, search_schema)
local nested_source_path = vim.fs.joinpath(search_nested, "source.graphql")
vim.fn.writefile({ "type Source { id: ID }" }, nested_source_path)
local nested_source = vim.fn.bufadd(nested_source_path)
vim.fn.bufload(nested_source)
local expected_search_root = vim.uv.fs_realpath(search_root) or vim.fs.normalize(search_root)
local expected_search_schema = vim.uv.fs_realpath(search_schema) or vim.fs.normalize(search_schema)
check(
  search._test.workspace_cwd(nested_source) == expected_search_root,
  "GraphQL search should use the workspace root, not the nested file directory"
)
local sibling_results, sibling_error
search.search({ bufnr = nested_source, pattern = "SiblingSchema", glob = "*.graphql" }, function(items, error)
  sibling_results, sibling_error = items, error
end)
check(
  vim.wait(1000, function() return sibling_results ~= nil or sibling_error ~= nil end, 20),
  "GraphQL sibling search should complete asynchronously"
)
check(
  not sibling_error
    and sibling_results
    and #sibling_results == 1
    and sibling_results[1].filename == expected_search_schema,
  "GraphQL search should find a sibling schema file"
)
vim.api.nvim_buf_delete(nested_source, { force = true })
vim.fn.delete(search_root, "rf")

local project = require("core.project")
check(project.get_linters == nil and project.should_enable_lsp == nil, "unused project helpers should be removed")

local gql_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(gql_buf, "/tmp/test_fallback.graphql")
vim.api.nvim_buf_set_lines(gql_buf, 0, -1, false, { "type Query { unknownField: UnknownType }" })
vim.api.nvim_set_current_buf(gql_buf)
vim.bo[gql_buf].filetype = "graphql"

local notified_key = nil
local orig_notify = require("core.notify").notify
require("core.notify").notify = function(key, custom_err, opts) notified_key = key end

local gd_map = vim.iter(vim.api.nvim_buf_get_keymap(gql_buf, "n")):find(function(map) return map.lhs == "gd" end)
check(gd_map ~= nil, "graphql ftplugin should define gd mapping")

vim.api.nvim_win_set_cursor(0, { 1, 20 })
gd_map.callback()

check(
  vim.wait(1000, function() return notified_key == "no_source_def" end, 20),
  "GraphQL gd fallback without LSP should notify no_source_def gracefully"
)
require("core.notify").notify = orig_notify
vim.api.nvim_buf_delete(gql_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Backlog regression test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Backlog regression test passed: %d assertions"):format(assertions))
