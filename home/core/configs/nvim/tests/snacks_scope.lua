local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local ok, snacks = pcall(require, "snacks")
if not ok then
  io.stderr:write("snacks failed to load: " .. tostring(snacks) .. "\n")
  vim.cmd("cquit 1")
end

local buf = vim.api.nvim_create_buf(false, false)
vim.bo[buf].filetype = "lua"
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "local function outer()",
  "  for i = 1, 10 do",
  "",
  "    local x = i * 2",
  "  end",
  "end",
})

local scope_result = nil
Snacks.scope.get(function(s) scope_result = s end, { buf = buf, pos = { 3, 0 }, async = false })

check(scope_result ~= nil, "scope should be detected on blank line inside loop")
if scope_result then
  check(
    scope_result.from == 2,
    "scope on blank line should start at the inner for-loop (line 2), got: " .. tostring(scope_result.from)
  )
  check(
    scope_result.to == 5,
    "scope on blank line should end at the inner for-loop (line 5), got: " .. tostring(scope_result.to)
  )
end

vim.api.nvim_buf_delete(buf, { force = true })

local ts_buf = vim.api.nvim_create_buf(false, false)
vim.bo[ts_buf].filetype = "typescript"
vim.api.nvim_buf_set_lines(ts_buf, 0, -1, false, {
  "function processOrder(props: any) {",
  "  const inventory = new SparePartInventoryAggregate(",
  "    {",
  "      ...props,",
  "      lots: mergedLots,",
  "      reservations: []",
  "    },",
  "    props.id.getValue(),",
  "    0",
  "  );",
  "}",
})

local obj_scope = nil
Snacks.scope.get(function(s) obj_scope = s end, { buf = ts_buf, pos = { 4, 6 }, async = false })
check(obj_scope ~= nil, "scope should be detected inside object argument")
if obj_scope then
  check(obj_scope.from == 3, "object argument scope should start at line 3, got: " .. tostring(obj_scope.from))
  check(obj_scope.to == 7, "object argument scope should end at line 7, got: " .. tostring(obj_scope.to))
end

local arg_scope = nil
Snacks.scope.get(function(s) arg_scope = s end, { buf = ts_buf, pos = { 8, 4 }, async = false })
check(arg_scope ~= nil, "scope should be detected inside function arguments")
if arg_scope then
  check(
    arg_scope.from == 2,
    "argument scope should start at constructor call line 2, got: " .. tostring(arg_scope.from)
  )
  check(arg_scope.to == 10, "argument scope should end at constructor call line 10, got: " .. tostring(arg_scope.to))
end

vim.api.nvim_buf_delete(ts_buf, { force = true })

local method_buf = vim.api.nvim_create_buf(false, false)
vim.bo[method_buf].filetype = "typescript"
vim.api.nvim_buf_set_lines(method_buf, 0, -1, false, {
  "class Aggregate {",
  "  public addNewLot(lotId: LotId, lotNumber: SparePartLotNumber): void {",
  "    const existingLot = this.getLotByLotNumber(lotNumber);",
  "",
  "    if (existingLot) {",
  "      throw new SparePartInventoryError('error');",
  "    }",
  "  }",
  "}",
})

local blank_line_scope = nil
Snacks.scope.get(function(s) blank_line_scope = s end, { buf = method_buf, pos = { 4, 0 }, async = false })
check(blank_line_scope ~= nil, "scope should be detected on blank line above if statement")
if blank_line_scope then
  check(
    blank_line_scope.from == 2,
    "scope on blank line between statements should encompass the method (line 2), got: "
      .. tostring(blank_line_scope.from)
  )
  check(
    blank_line_scope.to == 8,
    "scope on blank line between statements should encompass the method (line 8), got: "
      .. tostring(blank_line_scope.to)
  )
end

local if_scope = nil
Snacks.scope.get(function(s) if_scope = s end, { buf = method_buf, pos = { 6, 6 }, async = false })
check(if_scope ~= nil, "scope should be detected inside if statement")
if if_scope then
  check(if_scope.from == 5, "scope inside if statement should start at line 5, got: " .. tostring(if_scope.from))
  check(if_scope.to == 7, "scope inside if statement should end at line 7, got: " .. tostring(if_scope.to))
end

vim.api.nvim_buf_delete(method_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Snacks scope tests failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Snacks scope tests passed: %d assertions"):format(assertions))
