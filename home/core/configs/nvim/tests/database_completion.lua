-- Exercise cursor context and real completion sources without a database process.
local context = require("plugins.database.context")
local failures, assertions = {}, 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local cases = {
  { "INSERT INTO |", "table" },
  { "INSERT INTO public.|", "table" },
  { "INSERT INTO public.us|", "table" },
  { "UPDATE |", "table" },
  { "DELETE FROM |", "table" },
  { "DELETE FROM public.us|", "table" },
  { "INSERT INTO users (|)", "column", { "users" } },
  { "INSERT INTO users (id, em|) VALUES (1, 'x')", "column", { "users" } },
  { "INSERT INTO users AS u (|)", "column", { "users" } },
  { "UPDATE users SET |", "column", { "users" } },
  { "UPDATE public.users u SET u.|", "column", { "public.users" } },
  { "UPDATE users SET email = 'x', |", "column", { "users" } },
  { "UPDATE users SET email = 'x' WHERE |", "column", { "users" } },
  { "DELETE FROM users WHERE |", "column", { "users" } },
  { "DELETE FROM public.users AS u WHERE u.|", "column", { "public.users" } },
  { "DELETE FROM users RETURNING |", "column", { "users" } },
  { "INSERT INTO users VALUES (1) RETURNING |", "column", { "users" } },
  { "INSERT INTO users VALUES (1) ON CONFLICT (|) DO NOTHING", "column", { "users" } },
  { "INSERT INTO users VALUES (1) ON CONFLICT (id) DO UPDATE SET |", "column", { "users" } },
  { "INSERT INTO users VALUES (1) ON CONFLICT (id) DO UPDATE SET email = excluded.|", "column", { "users" } },
  { "INSERT INTO users VALUES (|)", "keyword" },
  { "INSERT INTO users SELECT | FROM orders", "column", { "orders" } },
  { "INSERT INTO users SELECT id FROM orders WHERE |", "column", { "orders" } },
  { "INSERT INTO users SELECT id FROM orders RETURNING |", "column", { "users" } },
  { "INSERT INTO users VALUES (1) ON DUPLICATE KEY UPDATE |", "column", { "users" } },
  { "UPDATE users u SET | FROM orders o WHERE o.user_id = u.id", "column", { "users" } },
  { "UPDATE users u SET email = o.| FROM sales.orders o", "column", { "sales.orders" } },
  { "DELETE FROM users u USING |", "table" },
  { "DELETE FROM users u USING orders o WHERE o.|", "column", { "orders" } },
  { "SELECT | FROM users", "column", { "users" } },
  { "SELECT u.| FROM public.users u", "column", { "public.users" } },
  { "SELECT id, | FROM users", "column", { "users" } },
  { "SELECT * FROM users, |", "table" },
  { "SELECT | FROM users, orders", "column", { "users", "orders" } },
  { "SELECT * FROM users u JOIN orders o ON o.| = u.id", "column", { "orders" } },
  { "SELECT id FROM users ORDER BY |", "column", { "users" } },
  { "UPDATE users SET\n\n -- heading\n |", "column", { "users" } },
  { "SELECT * FROM old u; UPDATE users u SET u.|", "column", { "users" } },
  { "UPDATE users SET email = '; FROM old' WHERE |", "column", { "users" } },
  { "UPDATE users /* FROM old; */ SET |", "column", { "users" } },
  { "UPDATE users SET email = $text$; FROM old$text$ WHERE |", "column", { "users" } },
  { "UPDATE users SET email = 'FR|OM old'", "none" },
  { "UPDATE users SET -- FR|OM old", "none" },
  { "UPDATE users SET /* FR|OM old */ email = 'x'", "none" },
  { 'UPDATE "sales"."User" AS "u" SET "u".|', "column", { '"sales"."User"' } },
  { "UPDATE `app`.`users` AS u SET u.|", "column", { "`app`.`users`" } },
  { "UPDATE `app`.`users` SET `users`.|", "column", { "`app`.`users`" } },
  { 'UPDATE "sales.with.dot"."User.Table" SET "User.Table".|', "column", { '"sales.with.dot"."User.Table"' } },
  { "WITH recent AS (SELECT id FROM orders) UPDATE users SET |", "column", { "users" } },
  { "UPDATE users SET email = (SELECT | FROM orders)", "column", { "orders" } },
  { "UPDATE users SET email = (SELECT id FROM orders) WHERE |", "column", { "users" } },
}

local function parse(marked)
  local cursor = assert(marked:find("|", 1, true)) - 1
  local text = marked:sub(1, cursor) .. marked:sub(cursor + 2)
  return context.parse(text, cursor), text, cursor
end
for _, case in ipairs(cases) do
  local result = parse(case[1])
  check(result.kind == case[2], case[1] .. ": expected " .. case[2] .. ", got " .. result.kind)
  if case[3] then
    check(vim.deep_equal(result.tables, case[3]), case[1] .. ": wrong tables " .. vim.inspect(result.tables))
  end
end

local bufnr = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(bufnr)
local url = "postgresql://localhost/completion_test"
vim.b[bufnr].db = url
local columns = require("plugins.database.columns")
local tables = require("plugins.database.tables")
columns.prime_cache(url, {
  { schema = "public", table = "users", col = "id", detail = "bigint" },
  { schema = "public", table = "users", col = "email", detail = "text" },
  { schema = "public", table = "orders", col = "id", detail = "bigint" },
  { schema = "public", table = "orders", col = "user_id", detail = "bigint" },
})
tables.prime_cache(url, { { schema = "public", name = "users" }, { schema = "public", name = "orders" } })

local function complete(source, marked)
  local _, text, cursor = parse(marked)
  local lines = vim.split(text, "\n", { plain = true })
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  local row, col = 1, cursor
  while col > #lines[row] do col = col - #lines[row] - 1; row = row + 1 end
  local result
  source.new():get_completions(
    { bufnr = bufnr, cursor = { row, col }, line = lines[row] },
    function(value) result = value end
  )
  return result
end
for _, statement in ipairs({
  "INSERT INTO users (|)", "UPDATE users SET |", "DELETE FROM users WHERE |",
  "UPDATE users SET\n\n |", "DELETE FROM users RETURNING |",
}) do
  local result = complete(columns, statement)
  check(result and #result.items == 2, statement .. ": should use cached target columns")
end
local joined = complete(columns, "SELECT | FROM users JOIN orders ON users.id = orders.user_id")
check(joined and #joined.items == 3, "joined columns should merge without duplicate labels")
local qualified = complete(columns, "UPDATE users u SET email = o.| FROM orders o")
check(qualified and #qualified.items == 2 and qualified.items[2].label == "user_id", "UPDATE FROM alias should use source columns")
check(complete(columns, "INSERT INTO public.|") == nil, "schema prefix should not fetch columns")
check(complete(tables, "UPDATE users SET |") == nil, "SET should not suggest tables")
for _, statement in ipairs({ "INSERT INTO |", "UPDATE public.|", "DELETE FROM |" }) do
  local result = complete(tables, statement)
  check(result and #result.items > 0, statement .. ": should suggest cached tables")
end
check(complete(require("plugins.database.keywords"), "UPDATE users SET email = 'x|'") == nil, "literal should suppress SQL keywords")

-- Real deferred callbacks must not leak columns across profiles or newer requests.
local shared = require("plugins.database.shared")
local original_fetch = shared.fetch_columns_async
local pending = {}
shared.fetch_columns_async = function(_, table_name, _, callback) pending[#pending + 1] = { table_name, callback } end
vim.b[bufnr].db = "postgresql://localhost/uncached"
local published = {}
local function request(statement)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { statement })
  columns.new():get_completions({ bufnr = bufnr, line = statement, cursor = { 1, #statement } }, function(result)
    published[#published + 1] = result
  end)
end
request("UPDATE users SET ")
request("DELETE FROM orders WHERE ")
pending[1][2]({ { col = "email", detail = "text" } })
check(#published == 0, "newer DML completion should reject an older response")
pending[2][2]({ { col = "user_id", detail = "bigint" } })
check(#published == 1 and published[1].items[1].label == "user_id", "latest DML response should publish")
request("UPDATE other SET ")
vim.b[bufnr].db = url
pending[3][2]({ { col = "secret", detail = "text" } })
check(#published == 1, "profile switch should reject old column metadata")
shared.fetch_columns_async = original_fetch
vim.api.nvim_buf_delete(bufnr, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Database completion failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end
print(("Database completion passed: %d assertions"):format(assertions))
