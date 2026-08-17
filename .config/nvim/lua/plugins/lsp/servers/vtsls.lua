local M = {}
local utils = require("core.notify")

M.settings = {
  typescript = {
    updateImportsOnFileMove = { enabled = "always" },
    inlayHints = {
      parameterNames             = { enabled = "all", suppressWhenArgumentMatchesName = false },
      parameterTypes             = { enabled = true },
      variableTypes              = { enabled = true, suppressWhenTypeMatchesName = false },
      propertyDeclarationTypes   = { enabled = true },
      functionLikeReturnTypes    = { enabled = true },
      enumMemberValues           = { enabled = true },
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
      parameterNames             = { enabled = "all", suppressWhenArgumentMatchesName = false },
      parameterTypes             = { enabled = true },
      variableTypes              = { enabled = true, suppressWhenTypeMatchesName = false },
      propertyDeclarationTypes   = { enabled = true },
      functionLikeReturnTypes    = { enabled = true },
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
            { sourceUri = source_uri, targetUri = target_uri }
          }
        },
      },
    }, function(err, result)
      if err then
        utils.notify("error_file_rename", err)
        return
      end
      if not vim.api.nvim_buf_is_valid(bufnr)
        or vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) ~= vim.fs.normalize(source)
      then
        utils.notify("error_file_rename", "The source buffer changed before rename completed")
        return
      end
      -- Ensure target directory exists before renaming
      local target_dir = vim.fn.fnamemodify(target, ":h")
      if vim.fn.isdirectory(target_dir) == 0 then
        vim.fn.mkdir(target_dir, "p")
      end

      -- Move the physical file and source buffer as one transaction.  The
      -- helper preserves unsaved text/modified state and rolls both names
      -- back if the import edit cannot be applied.  Import edits therefore
      -- never run before the physical/buffer rename has passed validation.
      local files = require("core.files")
      local ok, err_msg = files.rename_buffer_to(bufnr, target, {
        after_rename = function()
          if not result then return end
          local applied, apply_result, apply_error = pcall(vim.lsp.util.apply_workspace_edit, result, "utf-8")
          if not applied or apply_result == false then
            error(apply_error or "workspace edit was rejected")
          end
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
  local opts = { buffer = bufnr }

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
  vim.keymap.set("n", "<leader>cR", function() M.rename_file(client, bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Rename File & Update Imports" }))
end

return M
