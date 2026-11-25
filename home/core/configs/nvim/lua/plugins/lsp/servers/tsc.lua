local M = {}

local inlay_hint_method = "textDocument/inlayHint"
-- LSP 3.17 defines Type as 1; Neovim exposes this as a LuaCATS alias, not a runtime enum table.
---@type lsp.InlayHintKind
local type_hint_kind = 1

---@param label string|lsp.InlayHintLabelPart[]
---@return string
local function inlay_hint_label(label)
  if type(label) == "string" then return label end

  local parts = {}
  for _, part in ipairs(label) do
    parts[#parts + 1] = part.value
  end
  return table.concat(parts)
end

---@param label string
---@param opening_brace integer
---@return integer?
local function find_closing_brace(label, opening_brace)
  local depth = 0
  local quote
  local escaped = false
  for index = opening_brace, #label do
    local character = label:sub(index, index)
    if quote then
      if escaped then
        escaped = false
      elseif character == "\\" then
        escaped = true
      elseif character == quote then
        quote = nil
      end
    elseif character == '"' or character == "'" or character == "`" then
      quote = character
    elseif character == "{" then
      depth = depth + 1
    elseif character == "}" then
      depth = depth - 1
      if depth == 0 then return index end
    end
  end
end

local type_prefix = {
  [":"] = true,
  ["("] = true,
  ["["] = true,
  ["<"] = true,
  [","] = true,
  ["|"] = true,
  ["&"] = true,
  ["?"] = true,
  ["=>"] = true,
}

---@param label string
---@return {first: integer, after_last: integer}[]?
local function structural_type_ranges(label)
  if not label:match("^:") then return end

  local ranges = {}
  local previous
  local quote
  local escaped = false
  local index = 1

  while index <= #label do
    local character = label:sub(index, index)
    if quote then
      if escaped then
        escaped = false
      elseif character == "\\" then
        escaped = true
      elseif character == quote then
        quote = nil
      end
    elseif character == '"' or character == "'" or character == "`" then
      quote = character
      previous = character
    elseif character == "{" and type_prefix[previous] then
      local closing_brace = find_closing_brace(label, index)
      if not closing_brace then return end
      local binding_pattern = (previous == "(" or previous == ",")
        and label:find("^%s*%??%s*:", closing_brace + 1)
      if not binding_pattern and closing_brace > index + 1 then
        ranges[#ranges + 1] = { first = index + 1, after_last = closing_brace }
      end
      index = closing_brace
      previous = "}"
    elseif not character:match("%s") then
      previous = character == ">" and label:sub(index - 1, index) == "=>" and "=>" or character
    end

    index = index + 1
  end

  return #ranges > 0 and ranges or nil
end

---@param label string|lsp.InlayHintLabelPart[]
---@return string|lsp.InlayHintLabelPart[]?
local function collapse_structural_types(label)
  local text = inlay_hint_label(label)
  local ranges = structural_type_ranges(text)
  if not ranges then return end

  local parts = type(label) == "string" and { { value = label } } or label
  local collapsed = {}
  local index, offset, position = 1, 1, 1
  local function advance(limit, keep)
    while position < limit do
      local part = parts[index]
      local length = math.min(#part.value - offset + 1, limit - position)
      if keep and length > 0 then
        -- Keep links and hover text on the parts of the hint still displayed.
        local value = part.value:sub(offset, offset + length - 1)
        collapsed[#collapsed + 1] = vim.tbl_extend("force", part, { value = value })
      end
      position = position + length
      offset = offset + length
      if offset > #part.value then index, offset = index + 1, 1 end
    end
  end

  for _, range in ipairs(ranges) do
    advance(range.first, true)
    collapsed[#collapsed + 1] = { value = "..." }
    advance(range.after_last, false)
  end
  advance(#text + 1, true)

  return type(label) == "string" and inlay_hint_label(collapsed) or collapsed
end

M.handlers = {
  [inlay_hint_method] = function(err, result, ctx, config)
    if result then
      for _, hint in ipairs(result) do
        if hint.kind == type_hint_kind then
          local collapsed = collapse_structural_types(hint.label)
          if collapsed then hint.label = collapsed end
        end
      end
    end

    return vim.lsp.handlers[inlay_hint_method](err, result, ctx, config)
  end,
}

M.settings = {
  ["js/ts"] = {
    inlayHints = {
      parameterNames = { enabled = "all", suppressWhenArgumentMatchesName = false },
    },
    preferences = {
      preferTypeOnlyAutoImports = true,
      autoImportFileExcludePatterns = {
        "**/node_modules/**/dist/**",
        "**/node_modules/**/build/**",
        "**/node_modules/**/out/**",
        "**/dist/**",
        "**/build/**",
        "**/out/**",
      },
    },
  },
}

M.on_attach = require("plugins.lsp.typescript").on_attach

return M
