-- SQL keyword completion source.
-- Custom blink.cmp source for standard SQL keywords.

local SqlKeywordSource = {}
SqlKeywordSource.__index = SqlKeywordSource

function SqlKeywordSource.new() return setmetatable({}, SqlKeywordSource) end

local sql_keywords = {
  "SELECT",
  "FROM",
  "WHERE",
  "GROUP BY",
  "ORDER BY",
  "LIMIT",
  "OFFSET",
  "INSERT INTO",
  "VALUES",
  "RETURNING",
  "ON CONFLICT",
  "DO UPDATE",
  "DO NOTHING",
  "UPDATE",
  "SET",
  "DELETE FROM",
  "JOIN",
  "LEFT JOIN",
  "RIGHT JOIN",
  "INNER JOIN",
  "FULL JOIN",
  "CROSS JOIN",
  "ON",
  "USING",
  "AND",
  "OR",
  "NOT",
  "IN",
  "EXISTS",
  "BETWEEN",
  "LIKE",
  "ILIKE",
  "IS NULL",
  "IS NOT NULL",
  "AS",
  "DISTINCT",
  "UNION",
  "ALL",
  "CASE",
  "WHEN",
  "THEN",
  "ELSE",
  "END",
  "CREATE TABLE",
  "DROP TABLE",
  "ALTER TABLE",
  "INDEX",
  "PRIMARY KEY",
  "FOREIGN KEY",
  "VARCHAR",
  "TEXT",
  "INTEGER",
  "BIGINT",
  "NUMERIC",
  "BOOLEAN",
  "TIMESTAMP",
  "UUID",
  "JSONB",
}

function SqlKeywordSource:get_completions(ctx, callback)
  local context = require("plugins.database.context").for_buffer(
    ctx.bufnr or vim.api.nvim_get_current_buf(), ctx.cursor[1], ctx.cursor[2], ctx.line
  )
  if context.kind == "none" or context.qualifier then
    callback(nil)
    return
  end

  local items = {}
  for _, kw in ipairs(sql_keywords) do
    table.insert(items, {
      label = kw,
      kind = vim.lsp.protocol.CompletionItemKind.Keyword,
      detail = "SQL Keyword",
      insertText = kw,
      sortText = kw,
    })
  end

  callback({
    is_incomplete_forward = false,
    is_incomplete_backward = false,
    items = items,
  })
end

return SqlKeywordSource
