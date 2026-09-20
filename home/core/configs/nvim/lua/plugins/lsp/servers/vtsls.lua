local M = {}
local utils = require("core.notify")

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
---@return string?
local function collapse_structural_type(label)
  local _, opening_brace = label:find("^:%s*{")
  if not opening_brace then return end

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
      if depth == 0 then return label:sub(1, opening_brace) .. "..." .. label:sub(index) end
    end
  end
end

M.handlers = {
  [inlay_hint_method] = function(err, result, ctx, config)
    if result then
      for _, hint in ipairs(result) do
        if hint.kind == type_hint_kind then
          local collapsed = collapse_structural_type(inlay_hint_label(hint.label))
          if collapsed then hint.label = collapsed end
        end
      end
    end

    return vim.lsp.handlers[inlay_hint_method](err, result, ctx, config)
  end,
}

M.settings = {
  typescript = {
    updateImportsOnFileMove = { enabled = "always" },
    inlayHints = {
      parameterNames = { enabled = "all", suppressWhenArgumentMatchesName = false },
      parameterTypes = { enabled = true },
      variableTypes = { enabled = true, suppressWhenTypeMatchesName = false },
      propertyDeclarationTypes = { enabled = true },
      functionLikeReturnTypes = { enabled = true },
      enumMemberValues = { enabled = true },
    },
    preferences = {
      -- Exclude compiled dist/bundle files from auto-import suggestions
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
  javascript = {
    updateImportsOnFileMove = { enabled = "always" },
    inlayHints = {
      parameterNames = { enabled = "all", suppressWhenArgumentMatchesName = false },
      parameterTypes = { enabled = true },
      variableTypes = { enabled = true, suppressWhenTypeMatchesName = false },
      propertyDeclarationTypes = { enabled = true },
      functionLikeReturnTypes = { enabled = true },
    },
    preferences = {
      -- Exclude compiled dist/bundle files from auto-import suggestions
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

--- Rename a TypeScript/JavaScript file through vtsls while preserving the
--- source buffer's unsaved text and transactional physical path.
function M.rename_file(client, bufnr)
  local source = vim.api.nvim_buf_get_name(bufnr)
  if source == "" then return end

  vim.ui.input({ prompt = "Rename file to: ", default = source }, function(target)
    if not target or target == "" or target == source then return end

    local source_uri = vim.uri_from_fname(source)
    local target_uri = vim.uri_from_fname(target)

    client:request("workspace/executeCommand", {
      command = "_typescript.renameFile",
      arguments = {
        {
          files = {
            { sourceUri = source_uri, targetUri = target_uri },
          },
        },
      },
    }, function(err, result)
      if err then
        utils.notify("error_file_rename", err)
        return
      end
      if
        not vim.api.nvim_buf_is_valid(bufnr)
        or vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) ~= vim.fs.normalize(source)
      then
        utils.notify("error_file_rename", "The source buffer changed before rename completed")
        return
      end
      -- Ensure target directory exists before renaming
      local target_dir = vim.fn.fnamemodify(target, ":h")
      if vim.fn.isdirectory(target_dir) == 0 then vim.fn.mkdir(target_dir, "p") end

      -- Move the physical file and source buffer as one transaction.  The
      -- helper preserves unsaved text/modified state and rolls both names
      -- back if the import edit cannot be applied.  Import edits therefore
      -- never run before the physical/buffer rename has passed validation.
      local files = require("core.files")
      local ok, err_msg = files.rename_buffer_to(bufnr, target, {
        after_rename = function()
          if not result then return end
          local applied, apply_result, apply_error = pcall(vim.lsp.util.apply_workspace_edit, result, "utf-8")
          if not applied or apply_result == false then error(apply_error or "workspace edit was rejected") end
        end,
      })
      if ok then
        utils.notify("file_renamed")
      else
        utils.notify("error_disk_rename", err_msg)
      end
    end, bufnr)
  end)
end

-- Custom attach handler for TypeScript/JavaScript specific keymaps
function M.on_attach(client, bufnr)
  local opts = { buf = bufnr }

  -- 1. Organize Imports
  vim.keymap.set("n", "<leader>co", function()
    vim.lsp.buf.execute_command({
      command = "_typescript.organizeImports",
      arguments = { vim.api.nvim_buf_get_name(bufnr) },
    })
    utils.notify("imports_organized")
  end, vim.tbl_extend("force", opts, { desc = "Organize Imports (TS/JS)" }))

  vim.keymap.set("n", "<leader>cm", function()
    vim.lsp.buf.execute_command({
      command = "_typescript.addMissingImports",
      arguments = { vim.api.nvim_buf_get_name(bufnr) },
    })
    utils.notify("imports_added")
  end, vim.tbl_extend("force", opts, { desc = "Add Missing Imports (TS/JS)" }))

  -- 3. Go to Source Definition (jumps to source code implementation, not .d.ts)
  vim.keymap.set("n", "gS", function()
    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    client:request("workspace/executeCommand", {
      command = "_typescript.goToSourceDefinition",
      arguments = { params.textDocument.uri, params.position },
    }, function(err, result)
      if err then
        utils.notify("error_source_def", err)
        return
      end
      if result and result[1] then
        vim.lsp.util.show_document(result[1], "utf-8", { focus = true })
      else
        utils.notify("no_source_def")
      end
    end, bufnr)
  end, vim.tbl_extend("force", opts, { desc = "Go to Source Definition" }))

  -- 4. Rename File (renames file physically on disk and updates its workspace imports automatically)
  vim.keymap.set(
    "n",
    "<leader>cR",
    function() M.rename_file(client, bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Rename File & Update Imports" })
  )
end

return M
