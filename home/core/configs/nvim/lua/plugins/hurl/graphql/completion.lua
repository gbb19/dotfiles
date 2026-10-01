-- lua/plugins/hurl/graphql/completion.lua
-- Custom blink.cmp source for embedded GraphQL completion inside Hurl buffers.

local GqlCompletionSource = {}
GqlCompletionSource.__index = GqlCompletionSource

function GqlCompletionSource.new()
  return setmetatable({}, GqlCompletionSource)
end

local function is_nil(val)
  return val == nil or val == vim.NIL
end

local GRAPHQL_KEYWORDS = {
  { label = "query", kind = vim.lsp.protocol.CompletionItemKind.Keyword, detail = "GraphQL Operation" },
  { label = "mutation", kind = vim.lsp.protocol.CompletionItemKind.Keyword, detail = "GraphQL Operation" },
  { label = "subscription", kind = vim.lsp.protocol.CompletionItemKind.Keyword, detail = "GraphQL Operation" },
  { label = "fragment", kind = vim.lsp.protocol.CompletionItemKind.Keyword, detail = "GraphQL Fragment" },
  { label = "on", kind = vim.lsp.protocol.CompletionItemKind.Keyword, detail = "Type Condition" },
  { label = "true", kind = vim.lsp.protocol.CompletionItemKind.Value, detail = "Boolean Literal" },
  { label = "false", kind = vim.lsp.protocol.CompletionItemKind.Value, detail = "Boolean Literal" },
  { label = "null", kind = vim.lsp.protocol.CompletionItemKind.Value, detail = "Null Literal" },
}

---Check if the cursor is currently inside a ```graphql ... ``` block.
---@param bufnr integer
---@param cursor_row integer
---@return boolean
local function is_inside_graphql(bufnr, cursor_row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor_row, false)
  local in_block = false

  for _, l in ipairs(lines) do
    if l:match("^%s*```graphql") then
      in_block = true
    elseif l:match("^%s*```") and in_block then
      in_block = false
    end
  end

  return in_block
end

---Determine context: "args" if inside parentheses, "selection" if inside braces, "root" otherwise.
---@param text_before string
---@return "args"|"selection"|"root"
local function detect_context(text_before)
  -- Count unbalanced parens and braces
  local open_parens = 0
  local open_braces = 0

  for i = 1, #text_before do
    local char = text_before:sub(i, i)
    if char == "(" then open_parens = open_parens + 1
    elseif char == ")" and open_parens > 0 then open_parens = open_parens - 1
    elseif char == "{" then open_braces = open_braces + 1
    elseif char == "}" and open_braces > 0 then open_braces = open_braces - 1
    end
  end

  if open_parens > 0 then
    return "args"
  elseif open_braces > 0 then
    return "selection"
  end
  return "root"
end

function GqlCompletionSource:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or vim.api.nvim_get_current_buf()
  local cursor_row = ctx.cursor[1]
  local cursor_col = ctx.cursor[2]

  -- Only provide completions when inside a ```graphql block (or filetype is graphql)
  local ft = vim.bo[bufnr].filetype
  if ft ~= "graphql" and not is_inside_graphql(bufnr, cursor_row) then
    callback({ items = {} })
    return
  end

  local line = ctx.line or ""
  local line_before = line:sub(1, cursor_col)

  -- Get all text in current graphql block up to cursor
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor_row, false)
  local block_lines = {}
  local block_started = false

  for i = 1, #lines do
    local l = lines[i]
    if l:match("^%s*```graphql") then
      block_started = true
      block_lines = {}
    elseif block_started then
      if i == #lines then
        block_lines[#block_lines + 1] = line_before
      else
        block_lines[#block_lines + 1] = l
      end
    end
  end

  local block_text = table.concat(block_lines, "\n")

  local gql = require("plugins.hurl.graphql")
  local schema_mod = require("plugins.hurl.graphql.schema")
  local endpoint = gql.get_endpoint(bufnr)

  local items = {}
  local seen = {}

  local function add_item(item)
    if not seen[item.label] then
      seen[item.label] = true
      items[#items + 1] = item
    end
  end

  -- If schema is available, generate smart completions
  local schema = nil
  if endpoint then
    -- Check synchronous cache
    gql.get_schema(bufnr, function(s) schema = s end)
  end

  local ctx_info = schema_mod.resolve_cursor_context(block_text, schema)
  local context = ctx_info.context

  if schema then
    if context == "args" then
      if ctx_info.input_type_name and schema.types and schema.types[ctx_info.input_type_name] then
        -- Inside input object argument: e.g. filter: { ... }
        local in_t = schema.types[ctx_info.input_type_name]
        if not is_nil(in_t.inputFields) and type(in_t.inputFields) == "table" then
          for _, f in ipairs(in_t.inputFields) do
            local type_str = schema_mod.format_type(f.type)
            local doc = (not is_nil(f.description) and type(f.description) == "string") and f.description or ""
            add_item({
              label = f.name .. ":",
              kind = vim.lsp.protocol.CompletionItemKind.Field,
              detail = type_str .. " (on " .. ctx_info.input_type_name .. ")",
              documentation = doc,
              insertText = f.name .. ": ",
              sortText = "0_" .. f.name,
            })
          end
        end
      elseif ctx_info.field_def and not is_nil(ctx_info.field_def.args) and type(ctx_info.field_def.args) == "table" then
        -- Arguments for the specific field enclosing the cursor
        for _, a in ipairs(ctx_info.field_def.args) do
          local type_str = schema_mod.format_type(a.type)
          local doc = (not is_nil(a.description) and type(a.description) == "string") and a.description or ""
          add_item({
            label = a.name .. ":",
            kind = vim.lsp.protocol.CompletionItemKind.Variable,
            detail = type_str .. " (arg for " .. (ctx_info.field_name or "") .. ")",
            documentation = doc,
            insertText = a.name .. ": ",
            sortText = "0_" .. a.name,
          })
        end
      else
        -- Fallback: suggest args matching field_name across queries or mutations
        local target_name = ctx_info.field_name
        for _, q in ipairs(schema.queries or {}) do
          if not target_name or q.name == target_name then
            for _, a in ipairs(q.args or {}) do
              local type_str = schema_mod.format_type(a.type)
              local doc = (not is_nil(a.description) and type(a.description) == "string") and a.description or ""
              add_item({
                label = a.name .. ":",
                kind = vim.lsp.protocol.CompletionItemKind.Variable,
                detail = type_str .. " (arg for " .. q.name .. ")",
                documentation = doc,
                insertText = a.name .. ": ",
                sortText = "0_" .. a.name,
              })
            end
          end
        end
      end
    elseif context == "selection" then
      if ctx_info.type_def and not is_nil(ctx_info.type_def.fields) and type(ctx_info.type_def.fields) == "table" then
        -- Suggest fields ONLY belonging to this specific type!
        for _, f in ipairs(ctx_info.type_def.fields) do
          local ret_type = schema_mod.format_type(f.type)
          local doc = (not is_nil(f.description) and type(f.description) == "string") and f.description or ""
          add_item({
            label = f.name,
            kind = vim.lsp.protocol.CompletionItemKind.Field,
            detail = ret_type .. " (on " .. (ctx_info.type_name or "") .. ")",
            documentation = doc,
            insertText = f.name,
            sortText = "0_" .. f.name,
          })
        end
        -- Meta field __typename
        add_item({
          label = "__typename",
          kind = vim.lsp.protocol.CompletionItemKind.Field,
          detail = "String! (meta field)",
          insertText = "__typename",
          sortText = "9___typename",
        })
      else
        -- Unresolved type: if at root level or query root, suggest queries
        for _, q in ipairs(schema.queries or {}) do
          local doc = (not is_nil(q.description) and type(q.description) == "string") and q.description or ""
          add_item({
            label = q.name,
            kind = vim.lsp.protocol.CompletionItemKind.Function,
            detail = q.return_type .. (q.formatted_args ~= "" and (" " .. q.formatted_args) or ""),
            documentation = doc,
            insertText = q.name,
            sortText = "0_" .. q.name,
          })
        end
      end
    else -- context == "root"
      for _, kw in ipairs(GRAPHQL_KEYWORDS) do
        add_item(kw)
      end
      for _, q in ipairs(schema.queries or {}) do
        local doc = (not is_nil(q.description) and type(q.description) == "string") and q.description or ""
        add_item({
          label = q.name,
          kind = vim.lsp.protocol.CompletionItemKind.Function,
          detail = q.return_type .. (q.formatted_args ~= "" and (" " .. q.formatted_args) or ""),
          documentation = doc,
          insertText = q.name,
          sortText = "0_" .. q.name,
        })
      end
      for _, m in ipairs(schema.mutations or {}) do
        local doc = (not is_nil(m.description) and type(m.description) == "string") and m.description or ""
        add_item({
          label = m.name,
          kind = vim.lsp.protocol.CompletionItemKind.Function,
          detail = m.return_type .. (m.formatted_args ~= "" and (" " .. m.formatted_args) or ""),
          documentation = doc,
          insertText = m.name,
          sortText = "0_" .. m.name,
        })
      end
    end
  else
    for _, kw in ipairs(GRAPHQL_KEYWORDS) do
      add_item(kw)
    end
  end

  callback({
    is_incomplete_forward = false,
    is_incomplete_backward = false,
    items = items,
  })
end

return GqlCompletionSource
