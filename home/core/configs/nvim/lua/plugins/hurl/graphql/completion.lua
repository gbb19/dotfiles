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
      if ctx_info.is_value_pos then
        -- ─── 1. Cursor is after ':' in value position ────────────────────────
        local target_type_node = nil

        if ctx_info.input_type_name and ctx_info.input_field_def then
          target_type_node = ctx_info.input_field_def.type
        elseif ctx_info.arg_def then
          target_type_node = ctx_info.arg_def.type
        elseif ctx_info.field_def and ctx_info.field_def.args and ctx_info.arg_name then
          for _, a in ipairs(ctx_info.field_def.args) do
            if a.name == ctx_info.arg_name then
              target_type_node = a.type
              break
            end
          end
        end

        if target_type_node then
          local core_type = schema_mod.unwrap_type_name(target_type_node)
          local target_t = schema.types and schema.types[core_type]

          if target_t and target_t.kind == "ENUM" and not is_nil(target_t.enumValues) then
            for _, ev in ipairs(target_t.enumValues) do
              local doc = (not is_nil(ev.description) and type(ev.description) == "string") and ev.description or ""
              add_item({
                label = ev.name,
                kind = vim.lsp.protocol.CompletionItemKind.EnumMember,
                detail = "Enum (" .. core_type .. ")",
                documentation = doc,
                insertText = ev.name,
                sortText = "0_" .. ev.name,
              })
            end
          elseif target_t and target_t.kind == "INPUT_OBJECT" then
            local full_snip = schema_mod.generate_input_object_snippet(core_type, schema.types, true)
            add_item({
              label = "{ ... }",
              kind = vim.lsp.protocol.CompletionItemKind.Snippet,
              detail = core_type .. " (full template)",
              insertText = full_snip,
              insertTextFormat = 2,
              sortText = "0_template",
            })
            add_item({
              label = "{ }",
              kind = vim.lsp.protocol.CompletionItemKind.Snippet,
              detail = core_type .. " (empty object)",
              insertText = "{ $1 }",
              insertTextFormat = 2,
              sortText = "1_empty",
            })
          elseif core_type == "Boolean" then
            add_item({
              label = "true",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Boolean",
              insertText = "true",
              sortText = "0_true",
            })
            add_item({
              label = "false",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Boolean",
              insertText = "false",
              sortText = "0_false",
            })
          elseif core_type == "String" then
            add_item({
              label = '""',
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Empty String",
              insertText = '"$1"',
              insertTextFormat = 2,
              sortText = "0_empty_string",
            })
            local sample_name = ctx_info.input_field_name or ctx_info.arg_name
            if sample_name then
              add_item({
                label = '"' .. sample_name .. '"',
                kind = vim.lsp.protocol.CompletionItemKind.Value,
                detail = "Sample String",
                insertText = '"' .. sample_name .. '"',
                sortText = "1_sample",
              })
            end
          elseif core_type == "Int" then
            add_item({
              label = "0",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Int (0)",
              insertText = "0",
              sortText = "0_0",
            })
            add_item({
              label = "1",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Int (1)",
              insertText = "1",
              sortText = "0_1",
            })
          elseif core_type == "Float" then
            add_item({
              label = "0.0",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Float",
              insertText = "0.0",
              sortText = "0_0",
            })
          elseif core_type == "ID" then
            add_item({
              label = '"1"',
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "ID literal",
              insertText = '"$1"',
              insertTextFormat = 2,
              sortText = "0_id",
            })
          end

          if target_type_node.kind ~= "NON_NULL" then
            add_item({
              label = "null",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Null Literal",
              insertText = "null",
              sortText = "9_null",
            })
          end
        end
      else
        -- ─── 2. Cursor is expecting a FIELD or ARGUMENT name ─────────────────
        if ctx_info.input_type_name and schema.types and schema.types[ctx_info.input_type_name] then
          -- Inside input object: e.g. filter: { ... } or input: { ... }
          local in_t = schema.types[ctx_info.input_type_name]
          if not is_nil(in_t.inputFields) and type(in_t.inputFields) == "table" then
            -- Full template snippet for all fields inside this input object
            local all_snip = schema_mod.generate_input_object_snippet(ctx_info.input_type_name, schema.types, true)
            local inner_snip = all_snip:match("^%{%s*(.-)%s*%}$")
            if inner_snip and inner_snip ~= "" then
              add_item({
                label = "{ ...all fields }",
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = ctx_info.input_type_name .. " (fill all fields)",
                insertText = inner_snip,
                insertTextFormat = 2,
                sortText = "00_all_fields",
              })
            end

            for _, f in ipairs(in_t.inputFields) do
              local type_str = schema_mod.format_type(f.type)
              local doc = (not is_nil(f.description) and type(f.description) == "string") and f.description or ""

              -- Standard field completion
              add_item({
                label = f.name .. ":",
                kind = vim.lsp.protocol.CompletionItemKind.Field,
                detail = type_str .. " (on " .. ctx_info.input_type_name .. ")",
                documentation = doc,
                insertText = f.name .. ": ",
                sortText = "01_" .. f.name,
              })

              -- Smart field template with placeholder value
              local snip_val = schema_mod.generate_input_field_value_snippet(f, schema.types, 1)
              add_item({
                label = f.name .. ": [template]",
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = type_str .. " (with placeholder)",
                documentation = doc,
                insertText = f.name .. ": " .. snip_val,
                insertTextFormat = 2,
                sortText = "02_" .. f.name,
              })
            end
          end
        elseif ctx_info.field_def and not is_nil(ctx_info.field_def.args) and type(ctx_info.field_def.args) == "table" then
          -- Arguments for the specific field enclosing the cursor
          for _, a in ipairs(ctx_info.field_def.args) do
            local type_str = schema_mod.format_type(a.type)
            local doc = (not is_nil(a.description) and type(a.description) == "string") and a.description or ""
            local core_a = schema_mod.unwrap_type_name(a.type)
            local target_a = schema.types and schema.types[core_a]

            -- If argument is an INPUT_OBJECT, offer template snippets
            if target_a and target_a.kind == "INPUT_OBJECT" then
              local full_snip = schema_mod.generate_input_object_snippet(core_a, schema.types, true)
              add_item({
                label = a.name .. ": { ... }",
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = type_str .. " (with full template)",
                documentation = doc,
                insertText = a.name .. ": " .. full_snip,
                insertTextFormat = 2,
                sortText = "00_" .. a.name,
              })
              add_item({
                label = a.name .. ": { }",
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = type_str .. " (empty block)",
                documentation = doc,
                insertText = a.name .. ": { $1 }",
                insertTextFormat = 2,
                sortText = "01_" .. a.name,
              })
            end

            add_item({
              label = a.name .. ":",
              kind = vim.lsp.protocol.CompletionItemKind.Variable,
              detail = type_str .. " (arg for " .. (ctx_info.field_name or "") .. ")",
              documentation = doc,
              insertText = a.name .. ": ",
              sortText = "02_" .. a.name,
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
    elseif context == "variables" then
      if ctx_info.is_value_pos then
        local target_type_node = nil
        if ctx_info.active_field_def then
          target_type_node = ctx_info.active_field_def.type
        elseif ctx_info.var_depth == 1 and ctx_info.active_field_name and ctx_info.op_variables then
          local v = ctx_info.op_variables[ctx_info.active_field_name]
          if v then
            target_type_node = { kind = "NAMED", name = v.type_name }
          end
        end

        if target_type_node then
          local core_type = schema_mod.unwrap_type_name(target_type_node)
          local target_t = schema.types and schema.types[core_type]

          if target_t and target_t.kind == "ENUM" and not is_nil(target_t.enumValues) then
            for _, ev in ipairs(target_t.enumValues) do
              local doc = (not is_nil(ev.description) and type(ev.description) == "string") and ev.description or ""
              add_item({
                label = '"' .. ev.name .. '"',
                kind = vim.lsp.protocol.CompletionItemKind.EnumMember,
                detail = 'Enum ("' .. core_type .. '")',
                documentation = doc,
                insertText = '"' .. ev.name .. '"',
                sortText = "0_" .. ev.name,
              })
            end
          elseif target_t and target_t.kind == "INPUT_OBJECT" then
            local full_snip = schema_mod.generate_input_object_snippet(core_type, schema.types, false, true)
            add_item({
              label = "{ ... }",
              kind = vim.lsp.protocol.CompletionItemKind.Snippet,
              detail = core_type .. " (JSON template)",
              insertText = full_snip,
              insertTextFormat = 2,
              sortText = "0_template",
            })
            add_item({
              label = "{ }",
              kind = vim.lsp.protocol.CompletionItemKind.Snippet,
              detail = core_type .. " (empty JSON object)",
              insertText = "{\n  $1\n}",
              insertTextFormat = 2,
              sortText = "1_empty",
            })
          elseif core_type == "Boolean" then
            add_item({
              label = "true",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Boolean",
              insertText = "true",
              sortText = "0_true",
            })
            add_item({
              label = "false",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Boolean",
              insertText = "false",
              sortText = "0_false",
            })
          elseif core_type == "String" then
            add_item({
              label = '""',
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Empty String",
              insertText = '"$1"',
              insertTextFormat = 2,
              sortText = "0_empty_string",
            })
            local sample = ctx_info.active_field_name or "string"
            add_item({
              label = '"' .. sample .. '"',
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = 'Sample: "' .. sample .. '"',
              insertText = '"' .. sample .. '"',
              sortText = "1_sample",
            })
          elseif core_type == "Int" then
            add_item({
              label = "0",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Int (zero)",
              insertText = "0",
              sortText = "0_0",
            })
            add_item({
              label = "1",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Int (one)",
              insertText = "1",
              sortText = "0_1",
            })
          elseif core_type == "Float" then
            add_item({
              label = "0.0",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Float",
              insertText = "0.0",
              sortText = "0_0",
            })
            add_item({
              label = "1.0",
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "Float",
              insertText = "1.0",
              sortText = "0_1",
            })
          elseif core_type == "ID" then
            add_item({
              label = '"1"',
              kind = vim.lsp.protocol.CompletionItemKind.Value,
              detail = "ID literal",
              insertText = '"$1"',
              insertTextFormat = 2,
              sortText = "0_id",
            })
          end

          -- Hurl template variable suggestion e.g. {{variable}}
          add_item({
            label = "{{...}}",
            kind = vim.lsp.protocol.CompletionItemKind.Snippet,
            detail = "Hurl Template Variable",
            insertText = "{{${1:" .. (ctx_info.active_field_name or "var") .. "}}}",
            insertTextFormat = 2,
            sortText = "8_template",
          })

          add_item({
            label = "null",
            kind = vim.lsp.protocol.CompletionItemKind.Value,
            detail = "Null literal",
            insertText = "null",
            sortText = "9_null",
          })
        end
      else
        -- Key position inside variables block
        if ctx_info.var_depth == 1 then
          local op_vars = ctx_info.op_variables or {}
          for v_name, v_info in pairs(op_vars) do
            local t_name = v_info.type_name
            local t_def = schema.types and schema.types[t_name]
            if t_def and t_def.kind == "INPUT_OBJECT" then
              local full_snip = schema_mod.generate_input_object_snippet(t_name, schema.types, false, true)
              add_item({
                label = '"' .. v_name .. '": { ... }',
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = t_name .. " (full template)",
                insertText = '"' .. v_name .. '": ' .. full_snip,
                insertTextFormat = 2,
                sortText = "00_" .. v_name,
              })
              add_item({
                label = '"' .. v_name .. '": { }',
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = t_name .. " (empty JSON object)",
                insertText = '"' .. v_name .. '": {\n  $1\n}',
                insertTextFormat = 2,
                sortText = "01_" .. v_name,
              })
            end
            add_item({
              label = '"' .. v_name .. '":',
              kind = vim.lsp.protocol.CompletionItemKind.Variable,
              detail = "Variable (" .. t_name .. ")",
              insertText = '"' .. v_name .. '": ',
              sortText = "02_" .. v_name,
            })
          end
        else
          local active_type_name = ctx_info.active_input_type
          local active_t = active_type_name and schema.types and schema.types[active_type_name]
          if active_t and not is_nil(active_t.inputFields) then
            local all_snip = schema_mod.generate_input_object_snippet(active_type_name, schema.types, false, true)
            local inner_snip = all_snip:match("^%{%s*(.-)%s*%}$") or all_snip
            add_item({
              label = "{ ...all fields }",
              kind = vim.lsp.protocol.CompletionItemKind.Snippet,
              detail = active_type_name .. " (fill all fields)",
              insertText = inner_snip,
              insertTextFormat = 2,
              sortText = "00_all_fields",
            })

            for _, inf in ipairs(active_t.inputFields) do
              local doc = (not is_nil(inf.description) and type(inf.description) == "string") and inf.description or ""
              local val_snip = schema_mod.generate_input_field_value_snippet(inf, schema.types, 1, true)

              add_item({
                label = '"' .. inf.name .. '": [template]',
                kind = vim.lsp.protocol.CompletionItemKind.Snippet,
                detail = schema_mod.format_type(inf.type) .. " (with placeholder)",
                documentation = doc,
                insertText = '"' .. inf.name .. '": ' .. val_snip,
                insertTextFormat = 2,
                sortText = "02_" .. inf.name,
              })
              add_item({
                label = '"' .. inf.name .. '":',
                kind = vim.lsp.protocol.CompletionItemKind.Field,
                detail = schema_mod.format_type(inf.type) .. " (on " .. active_type_name .. ")",
                documentation = doc,
                insertText = '"' .. inf.name .. '": ',
                sortText = "01_" .. inf.name,
              })
            end
          end
        end
      end
    else -- context == "root"
      add_item({
        label = "variables { ... }",
        kind = vim.lsp.protocol.CompletionItemKind.Snippet,
        detail = "Hurl GraphQL Variables Block",
        insertText = "variables {\n  $1\n}",
        insertTextFormat = 2,
        sortText = "0_variables",
      })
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
