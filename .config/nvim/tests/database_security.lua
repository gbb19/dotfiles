-- Verify database process, credential, parsing, and safety boundaries.

local failures = {}
local assertions = 0
local original_system = vim.system

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function contains(list, expected)
  for _, value in ipairs(list) do
    if value == expected then return true end
  end
  return false
end

local uri = require("plugins.database.uri")
local parsed = uri.parse("mysql://user:p%40ss@[::1]:3307/my%2Ddb?ssl-mode=REQUIRED")
check(parsed and parsed.user == "user", "MySQL URI user decoding changed")
check(parsed and parsed.password == "p@ss", "MySQL URI password decoding changed")
check(parsed and parsed.host == "::1" and parsed.port == "3307", "IPv6 host parsing changed")
check(parsed and parsed.path == "my-db", "database path decoding changed")
check(uri.sqlite_path("sqlite:///private/tmp/app.db") == "/private/tmp/app.db", "absolute SQLite path changed")
check(uri.sqlite_path("sqlite://data/app.db") == "data/app.db", "relative SQLite path changed")
local sanitized_query_password, query_password = uri.without_password(
  "postgresql://alice@localhost/app?sslmode=require&password=s%3Aecret"
)
check(query_password == "s:ecret", "PostgreSQL query password decoding changed")
check(not sanitized_query_password:find("password=", 1, true), "PostgreSQL query password leaked into argv")

local postgres = require("plugins.database.adapters.postgres")
local pg_spec, pg_error = postgres.build_process("postgresql://alice:s%3Aecret@localhost/app", {})
check(pg_spec ~= nil, "PostgreSQL process build failed: " .. tostring(pg_error))
if pg_spec then
  local command = table.concat(pg_spec.cmd, " ")
  check(not command:find("s:secret", 1, true), "PostgreSQL password leaked into argv")
  check(command:find("postgresql://alice@localhost/app", 1, true) ~= nil, "PostgreSQL sanitized URI changed")
  local stat = pg_spec.env and vim.uv.fs_stat(pg_spec.env.PGPASSFILE)
  check(stat and bit.band(stat.mode, 63) == 0, "PostgreSQL credential file must be mode 0600")
  local credential_path = pg_spec.env.PGPASSFILE
  pg_spec.cleanup()
  check(vim.uv.fs_stat(credential_path) == nil, "PostgreSQL credential file was not removed")
end

local mysql = require("plugins.database.adapters.mysql")
local my_spec, my_error = mysql.build_process(
  "mysql://alice:p%40ss@db.example:3307/app?ssl-mode=REQUIRED",
  { format = "machine", connect_timeout = 3 }
)
check(my_spec ~= nil, "MySQL process build failed: " .. tostring(my_error))
if my_spec then
  local command = table.concat(my_spec.cmd, " ")
  check(not command:find("p@ss", 1, true), "MySQL password leaked into argv")
  check(not command:find("mysql://", 1, true), "raw MySQL URI should not be passed to mysql")
  check(my_spec.cmd[2]:match("^--defaults%-extra%-file=") ~= nil, "MySQL credential option must be first")
  check(contains(my_spec.cmd, "--database=app"), "MySQL database option changed")
  check(contains(my_spec.cmd, "--ssl-mode=REQUIRED"), "allowlisted MySQL URI option changed")
  local credential_path = my_spec.cmd[2]:match("^--defaults%-extra%-file=(.+)$")
  local stat = credential_path and vim.uv.fs_stat(credential_path)
  check(stat and bit.band(stat.mode, 63) == 0, "MySQL credential file must be mode 0600")
  my_spec.cleanup()
  check(vim.uv.fs_stat(credential_path) == nil, "MySQL credential file was not removed")
end

local delimited = require("plugins.database.delimited")
local csv = delimited.parse_csv('name,notes\n"Ada, A.","line 1\nline 2"\n')
check(csv[2][1] == "Ada, A." and csv[2][2] == "line 1\nline 2", "quoted CSV parsing changed")
local mysql_rows = delimited.parse_mysql_tsv("name\tnotes\nAda\tline\\nnext\n")
check(mysql_rows[2][2] == "line\nnext", "MySQL batch escape parsing changed")
local json = delimited.to_json({ { "name", "note" }, { "Ada", "line\nnext" } })
local decoded = vim.json.decode(json)
check(decoded[1].name == "Ada" and decoded[1].note == "line\nnext", "JSON export encoding changed")

local safety = require("plugins.database.safety")
local safety_buf = vim.api.nvim_create_buf(false, true)
vim.b[safety_buf].db_profile = "PROD"
check(safety.is_production(safety_buf, "postgresql://localhost/app"), "production profile detection changed")
vim.b[safety_buf].db_profile = "product-catalog"
check(not safety.is_production(safety_buf, "postgresql://localhost/app"), "production detection became over-broad")
check(safety.is_explain_safe("WITH x AS (SELECT 1) SELECT * FROM x"), "read-only CTE should be explainable")
check(not safety.is_explain_safe("WITH gone AS (DELETE FROM users RETURNING *) SELECT * FROM gone"), "write CTE must not be explained with ANALYZE")
check(not safety.is_explain_safe("UPDATE users SET active = true"), "write query must not be explained with ANALYZE")
check(safety.is_explain_safe("SELECT 'delete from users' AS example"), "SQL string content should not trigger write detection")
vim.api.nvim_buf_delete(safety_buf, { force = true })

local guarded_buf = vim.api.nvim_create_buf(false, true)
vim.b[guarded_buf].db_profile = "production"
local original_input = vim.ui.input
local guarded_system_calls = 0
vim.ui.input = function(_, callback) callback("no") end
vim.system = function()
  guarded_system_calls = guarded_system_calls + 1
  return { kill = function() end }
end
require("plugins.database.query").run_query_async(
  "postgresql://localhost/app",
  "SELECT 1;",
  guarded_buf,
  "guarded"
)
vim.ui.input = original_input
vim.system = original_system
check(guarded_system_calls == 0, "direct query API bypassed the production guard")
vim.api.nvim_buf_delete(guarded_buf, { force = true })

local _, _, column_error = postgres.build_column(
  "postgresql://localhost/app",
  "public.user's"
)
check(column_error == nil, "PostgreSQL metadata process build changed")
local column_spec = select(1, postgres.build_column("postgresql://localhost/app", "public.user's"))
check(column_spec.stdin:find("user''s", 1, true) ~= nil, "metadata SQL literal was not escaped")

local runner = require("plugins.database.runner")
local capped
vim.system = function(_, opts, callback)
  opts.stdout(nil, string.rep("x", 64))
  callback({ code = 143, stdout = "", stderr = "" })
  return { kill = function() end }
end
runner.run({ cmd = { "sh" } }, { max_output_bytes = 16, timeout_ms = 1000 }, function(result)
  capped = result.output_limit
end)
vim.system = original_system
vim.wait(500, function() return capped ~= nil end)
check(capped == true, "streaming output cap changed")

local results = require("plugins.database.results")
local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(source, "/tmp/database-security-history.sql")
vim.bo[source].filetype = "sql"

local process_callbacks = {}
local fourth_busy
vim.system = function(_, _, callback)
  process_callbacks[#process_callbacks + 1] = callback
  return { kill = function() end }
end
for index = 1, 3 do
  runner.run(
    { cmd = { "sh" } },
    { bufnr = source, scope = index == 3 and "explain" or "query" },
    function() end
  )
end
runner.run({ cmd = { "sh" } }, { bufnr = source, scope = "query" }, function(result)
  fourth_busy = result.busy
end)
check(fourth_busy == true, "concurrent user database processes should respect the configured cap")
for _, callback in ipairs(process_callbacks) do callback({ code = 0, stdout = "", stderr = "" }) end
vim.wait(500, function()
  return not require("plugins.database.jobs").has_for_buf(source, { "query", "explain" })
end)
vim.system = original_system

local timed_out
local cleaned_up = false
runner.run({
  cmd = { "sh", "-c", "exec sleep 1" },
  cleanup = function() cleaned_up = true end,
}, {
  bufnr = source,
  timeout_ms = 10,
  max_output_bytes = 1024,
}, function(result)
  timed_out = result.timed_out
end)
vim.wait(1000, function() return timed_out ~= nil end)
check(timed_out == true, "database process timeout changed")
check(cleaned_up, "database process cleanup must run after timeout")

local insecure_profile = vim.fs.joinpath(vim.fn.stdpath("run"), "database-security-insecure.db")
local profile_fd = assert(vim.uv.fs_open(insecure_profile, "w", 420)) -- 0644
vim.uv.fs_write(profile_fd, "prod=postgresql://user:secret@localhost/app\n", 0)
vim.uv.fs_close(profile_fd)
vim.b[source].db_file_path = insecure_profile
require("plugins.database.db").test_connection_async(
  "postgresql://user:secret@localhost/app",
  source,
  "prod"
)
check(vim.b[source].db_connection_status == "failed", "insecure inline-password profile should be blocked")
vim.uv.fs_unlink(insecure_profile)
vim.b[source].db_file_path = nil

local query_callbacks = {}
vim.system = function(_, _, callback)
  query_callbacks[#query_callbacks + 1] = callback
  return { kill = function() end }
end
local query = require("plugins.database.query")
query.run_query_async("postgresql://localhost/app", "SELECT 1;", source, "first")
query.run_query_async("postgresql://localhost/app", "SELECT 2;", source, "second")
query_callbacks[2]({ code = 0, stdout = "value\n-----\n2\n", stderr = "" })
vim.wait(500, function() return #results.entries(source) == 1 end)
query_callbacks[1]({ code = 0, stdout = "value\n-----\n1\n", stderr = "" })
vim.wait(500, function() return #results.entries(source) == 2 end)
vim.system = original_system
local concurrent_entries = results.entries(source)
check(
  concurrent_entries[1].title == "first" and concurrent_entries[2].title == "second",
  "query callbacks should retain launch order when they complete out of order"
)
check(
  results.active_for_source(source) == concurrent_entries[2],
  "late completion of an older query should not replace the latest result"
)
results.clear(results.owner_for_buffer(source))

vim.g.database_max_history = 2
local first = results.create({ source_buf = source, lines = { "first" }, open = false })
results.create({ source_buf = source, lines = { "second" }, open = false })
results.create({ source_buf = source, lines = { "third" }, open = false })
check(#results.entries(source) == 2, "result history limit changed")
check(not vim.api.nvim_buf_is_valid(first.bufnr), "oldest result buffer should be evicted")
local owner = results.owner_for_buffer(source)
if owner then results.clear(owner) end
vim.api.nvim_buf_delete(source, { force = true })
vim.g.database_max_history = nil

if #failures > 0 then
  io.stderr:write(("Database security test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Database security test passed: %d assertions"):format(assertions))
