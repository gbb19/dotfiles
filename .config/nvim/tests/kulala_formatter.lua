-- tests/kulala_formatter.lua
-- Tests for Kulala HTTP/GraphQL/JSON buffer formatter.

local function check(condition, message)
  if not condition then
    error(message or "assertion failed", 2)
  end
end

local formatter = require("plugins.kulala.formatter")

local unformatted = {
  "### request_one  ",
  "# @name test_name  ",
  "POST {{URL}}/api HTTP/1.1  ",
  "Content-Type: application/json  ",
  "",
  "query GetSummary($id: String) {",
  "summary(id: $id) {",
  "name",
  "}",
  "}",
  '{  "id" :   "123"  }',
}

local formatted = formatter.format_lines(unformatted)
check(type(formatted) == "table", "formatter should return a table of lines")

local text = table.concat(formatted, "\n")
check(text:find("### request_one", 1, true) ~= nil, "header section should be preserved without trailing spaces")
check(not text:find("request_one  ", 1, true), "trailing spaces should be trimmed")
check(text:find("  summary(id: $id) {", 1, true) ~= nil, "GraphQL query body should be indented")
check(text:find('"id": "123"', 1, true) ~= nil, "JSON variables body should be formatted with 2 spaces")

print("Kulala formatter test passed")
