-- lua/plugins/hurl/graphql/picker.lua
-- Interactive GraphQL Query & Mutation explorer using Snacks Picker or vim.ui.select.

local M = {}

local schema_mod = require("plugins.hurl.graphql.schema")

---Check if cursor is currently between ```graphql and ```
---@param bufnr integer
---@param cursor_line integer
---@return boolean in_block, integer|nil block_start_line, integer|nil block_end_line
local function find_graphql_fence(bufnr, cursor_line)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local start_line = nil

  for i = 1, cursor_line do
    local l = lines[i]
    if l and l:match("^%s*```graphql") then
      start_line = i
    elseif l and l:match("^%s*```") and start_line then
      start_line = nil
    end
  end

  if not start_line then
    return false, nil, nil
  end

  local end_line = nil
  for i = cursor_line, #lines do
    local l = lines[i]
    if l and l:match("^%s*```$") and i > start_line then
      end_line = i
      break
    end
  end

  return true, start_line, end_line
end

---Insert generated GraphQL snippet into buffer at cursor.
---@param bufnr integer
---@param snippet string
---@param endpoint? string
local function insert_snippet(bufnr, snippet, endpoint)
  local win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(win)
  local row = cursor[1]

  local in_block, _, _ = find_graphql_fence(bufnr, row)
  local snippet_lines = vim.split(snippet, "\n", { plain = true })

  if in_block then
    -- Cursor is inside a ```graphql block: insert snippet at current line
    vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, snippet_lines)
    vim.api.nvim_win_set_cursor(win, { row + #snippet_lines - 1, 0 })
  else
    -- Cursor is on a normal line: insert complete Hurl request block
    local ep = endpoint or "https://rickandmortyapi.com/graphql"
    local full_block = {
      "POST " .. ep,
      "```graphql",
    }
    vim.list_extend(full_block, snippet_lines)
    full_block[#full_block + 1] = "```"
    full_block[#full_block + 1] = "HTTP 200"
    full_block[#full_block + 1] = ""

    local current_line_text = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
    local replace_current = vim.trim(current_line_text) == ""

    if replace_current then
      vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, full_block)
    else
      vim.api.nvim_buf_set_lines(bufnr, row, row, false, full_block)
    end
    vim.api.nvim_win_set_cursor(win, { row + #full_block - 2, 0 })
  end
end

local function is_nil(val)
  return val == nil or val == vim.NIL
end

---Build text description for preview window.
---@param item table
---@param schema table
---@return string[]
local function build_preview_lines(item, schema)
  local lines = {}
  lines[#lines + 1] = ("%s: %s"):format(item.kind, item.name)
  lines[#lines + 1] = ("Returns: %s"):format(item.return_type)
  lines[#lines + 1] = ""

  if not is_nil(item.description) and item.description ~= "" then
    lines[#lines + 1] = "=== Description ==="
    lines[#lines + 1] = item.description
    lines[#lines + 1] = ""
  end

  if item.args and #item.args > 0 then
    lines[#lines + 1] = "=== Arguments ==="
    for _, a in ipairs(item.args) do
      local def = (not is_nil(a.defaultValue)) and (" = " .. tostring(a.defaultValue)) or ""
      lines[#lines + 1] = ("  %s: %s%s"):format(a.name, schema_mod.format_type(a.type), def)
      if not is_nil(a.description) and a.description ~= "" then
        lines[#lines + 1] = ("    -- %s"):format(a.description)
      end
      local arg_core_type = schema_mod.unwrap_type_name(a.type)
      local input_t = schema.types and schema.types[arg_core_type]
      if input_t and not is_nil(input_t.inputFields) and #input_t.inputFields > 0 then
        lines[#lines + 1] = ("    Input Fields for %s:"):format(arg_core_type)
        for _, inf in ipairs(input_t.inputFields) do
          lines[#lines + 1] = ("      . %s: %s"):format(inf.name, schema_mod.format_type(inf.type))
        end
      end
    end
    lines[#lines + 1] = ""
  end

  local core_type = schema.types and schema.types[item.core_type_name]
  if core_type and not is_nil(core_type.fields) and type(core_type.fields) == "table" and #core_type.fields > 0 then
    lines[#lines + 1] = ("=== Available Fields in %s ==="):format(item.core_type_name)
    for _, f in ipairs(core_type.fields) do
      lines[#lines + 1] = ("  %s: %s"):format(f.name, schema_mod.format_type(f.type))
    end
    lines[#lines + 1] = ""
  end

  lines[#lines + 1] = item.kind == "Mutation" and "=== Mutation Template ===" or "=== Query Template ==="
  local snippet = schema_mod.generate_snippet(item, schema)
  vim.list_extend(lines, vim.split(snippet, "\n", { plain = true }))

  return lines
end

---Open interactive picker to search and insert GraphQL operations.
---@param bufnr? integer
function M.open(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local gql = require("plugins.hurl.graphql")

  gql.get_schema(bufnr, function(schema, endpoint)
    if not schema then return end

    local items = {}
    for _, q in ipairs(schema.queries) do
      items[#items + 1] = q
    end
    for _, m in ipairs(schema.mutations) do
      items[#items + 1] = m
    end

    if #items == 0 then
      require("core.notify").notify("hurl_graphql_none", "No queries or mutations found in schema", {
        title = "GraphQL",
      })
      return
    end

    -- Format display string
    local function format_item(item)
      local badge = item.kind == "Query" and "[Query]" or "[Mutation]"
      local args = item.formatted_args ~= "" and (" " .. item.formatted_args) or ""
      return ("%-10s %s%s -> %s"):format(badge, item.name, args, item.return_type)
    end

    -- Try Snacks picker first if available
    local ok_snacks, snacks = pcall(require, "snacks")
    if ok_snacks and snacks.picker then
      snacks.picker({
        source = "graphql_operations",
        title = "GraphQL Operations (" .. vim.fn.fnamemodify(endpoint or "", ":t") .. ")",
        finder = function()
          local entries = {}
          for idx, it in ipairs(items) do
            entries[#entries + 1] = {
              idx = idx,
              text = format_item(it),
              item = it,
            }
          end
          return entries
        end,
        format = function(entry)
          local it = entry.item
          local badge_hl = it.kind == "Query" and "DiagnosticInfo" or "DiagnosticWarn"
          local name_hl = "Function"
          local type_hl = "Type"
          return {
            { it.kind == "Query" and "Query " or "Mutat ", badge_hl },
            { it.name, name_hl },
            { it.formatted_args, "Special" },
            { " -> " .. it.return_type, type_hl },
          }
        end,
        preview = function(ctx)
          if not ctx.item or not ctx.item.item then return end
          local it = ctx.item.item
          ctx.preview:set_title(it.kind .. ": " .. it.name)
          local preview_lines = build_preview_lines(it, schema)
          vim.api.nvim_buf_set_lines(ctx.buf, 0, -1, false, preview_lines)
          vim.bo[ctx.buf].filetype = "graphql"
        end,
        confirm = function(picker, entry)
          picker:close()
          if entry and entry.item then
            local snippet = schema_mod.generate_snippet(entry.item, schema)
            insert_snippet(bufnr, snippet, endpoint)
          end
        end,
      })
      return
    end

    -- Fallback to standard vim.ui.select
    vim.ui.select(items, {
      prompt = "Select GraphQL Operation:",
      format_item = format_item,
    }, function(choice)
      if choice then
        local snippet = schema_mod.generate_snippet(choice, schema)
        insert_snippet(bufnr, snippet, endpoint)
      end
    end)
  end)
end

return M
