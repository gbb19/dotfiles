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

---@param label string
---@return string?
local function collapse_structural_types(label)
  if not label:match("^:") then return end

  local collapsed = {}
  local changed = false
  local expect_member = false
  local quote
  local escaped = false
  local parentheses = 0
  local brackets = 0
  local angles = 0
  local index = 1

  while index <= #label do
    local character = label:sub(index, index)
    collapsed[#collapsed + 1] = character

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
      expect_member = false
    elseif index == 1 and character == ":" then
      expect_member = true
    elseif expect_member and character:match("%s") then
      -- Keep waiting for the first token in this union/intersection member.
    elseif expect_member and character == "(" then
      parentheses = parentheses + 1
    elseif expect_member and character == "{" then
      local closing_brace = find_closing_brace(label, index)
      if not closing_brace then return end
      collapsed[#collapsed + 1] = "...}"
      index = closing_brace
      changed = true
      expect_member = false
    else
      if character == "(" then
        parentheses = parentheses + 1
      elseif character == ")" then
        parentheses = math.max(0, parentheses - 1)
      elseif character == "[" then
        brackets = brackets + 1
      elseif character == "]" then
        brackets = math.max(0, brackets - 1)
      elseif character == "<" then
        angles = angles + 1
      elseif character == ">" and angles > 0 then
        angles = angles - 1
      end

      if
        (character == "|" or character == "&")
        and parentheses == 0
        and brackets == 0
        and angles == 0
      then
        expect_member = true
      elseif not character:match("%s") then
        expect_member = false
      end
    end

    index = index + 1
  end

  return changed and table.concat(collapsed) or nil
end

M.handlers = {
  [inlay_hint_method] = function(err, result, ctx, config)
    if result then
      for _, hint in ipairs(result) do
        if hint.kind == type_hint_kind then
          local collapsed = collapse_structural_types(inlay_hint_label(hint.label))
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
