-- lua/plugins/hurl/completion.lua
-- Custom blink.cmp completion source for Hurl template variables {{variable}}.

local env_mod = require("plugins.hurl.environment")

local HurlVarSource = {}
HurlVarSource.__index = HurlVarSource

function HurlVarSource.new()
  return setmetatable({}, HurlVarSource)
end

function HurlVarSource:get_trigger_characters()
  return { "{" }
end

---Generate completion items for Hurl variables when typing {{...}}.
---@param ctx table blink.cmp context
---@param callback fun(response: table|nil)
function HurlVarSource:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    callback(nil)
    return
  end

  local cursor_col = ctx.cursor[2]
  local line = ctx.line or ""
  local text_before = line:sub(1, cursor_col)

  -- Check if cursor is preceded by {{ (with optional partial variable name)
  local var_prefix = text_before:match("{{([%w_]*)$")
  if not var_prefix then
    callback({
      is_incomplete_forward = false,
      is_incomplete_backward = false,
      items = {},
    })
    return
  end

  local text_after = line:sub(cursor_col + 1)
  local suffix = ""
  if not text_after:match("^[%w_]*%s*}}") then
    if text_after:match("^[%w_]*%s*}") then
      suffix = "}"
    else
      suffix = "}}"
    end
  end

  local all_vars = env_mod.get_all_variables(bufnr, ctx.cursor[1])
  local items = {}

  for _, v in pairs(all_vars) do
    local doc_lines = {
      "# `{{" .. v.name .. "}}`",
      "",
      "**Source**: `" .. v.source .. "`",
      "**Value / Expression**: `" .. v.value .. "`",
    }
    if v.file then
      doc_lines[#doc_lines + 1] = "**File**: `" .. v.file .. "`"
    end

    local detail = v.value
    if #detail > 35 then
      detail = detail:sub(1, 32) .. "..."
    end
    if v.source then
      detail = detail .. " (" .. v.source .. ")"
    end

    items[#items + 1] = {
      label = v.name,
      kind = vim.lsp.protocol.CompletionItemKind.Variable,
      detail = detail,
      documentation = table.concat(doc_lines, "\n"),
      insertText = v.name .. suffix,
      sortText = (v.kind == "capture" and "0_" or "1_") .. v.name,
    }
  end

  table.sort(items, function(a, b) return a.sortText < b.sortText end)

  callback({
    is_incomplete_forward = false,
    is_incomplete_backward = false,
    items = items,
  })
end

return HurlVarSource
