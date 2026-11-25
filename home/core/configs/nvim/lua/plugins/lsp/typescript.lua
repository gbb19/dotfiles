local M = {}
local notify = require("core.notify").notify
local choices = { "auto", "tsc", "vtsls" }
local backends = { "tsc", "vtsls" }
local workspace_choices = {}
local automatic_choices = {}

local function preference(root, bufnr)
  if workspace_choices[root] then return workspace_choices[root] end
  local primary = require("core.workspace_security").root
  if (vim.b[bufnr].workspace_security_root or primary) == primary then
    local choice = vim.g.project_typescript_lsp
    if vim.tbl_contains(choices, choice) then return choice end
  end
  return "auto"
end

local function detect_backend(root)
  local sdk = vim.fs.joinpath(root, "node_modules/typescript")
  if vim.fn.filereadable(vim.fs.joinpath(sdk, "lib/tsserver.js")) ~= 1 then return "tsc" end
  local read, lines = pcall(vim.fn.readfile, vim.fs.joinpath(sdk, "package.json"))
  if not read then return "tsc" end
  local decoded, manifest = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not decoded or type(manifest) ~= "table" or type(manifest.version) ~= "string" then return "tsc" end
  local major = tonumber(manifest.version:match("^(%d+)%."))
  if major and major < 7 then return "vtsls" end
  return "tsc"
end

local function backend(root, bufnr)
  local choice = preference(root, bufnr)
  if choice ~= "auto" then return choice end
  -- Keep the same client across buffers until an explicit switch or restart.
  automatic_choices[root] = automatic_choices[root] or detect_backend(root)
  return automatic_choices[root]
end

function M.is_backend(name) return vim.tbl_contains(backends, name) end

---Gate the upstream servers so only the chosen one attaches at a given root.
function M.root_for(name, discover, resolve)
  return function(bufnr, on_dir)
    discover(bufnr, function(root)
      if backend(root, bufnr) ~= name then return end
      if name == "vtsls" then
        on_dir(root)
      else
        resolve(bufnr, on_dir)
      end
    end)
  end
end

function M.setup(discover)
  local function select_server(bufnr, root, choice)
    -- The picker can complete after its buffer or workspace is closed.
    if not choice or not vim.api.nvim_buf_is_valid(bufnr) then return end
    discover(bufnr, function(current_root)
      if current_root ~= root then return end
      local previous = workspace_choices[root]
      local previous_auto = automatic_choices[root]
      workspace_choices[root] = choice
      if choice == "auto" then automatic_choices[root] = nil end
      local name = backend(root, bufnr)
      local config = vim.lsp.config[name]
      local resolved_root
      local cmd = config.cmd
      if type(cmd) ~= "table" or vim.fn.executable(cmd[1]) == 1 then
        config.root_dir(bufnr, function(resolved) resolved_root = resolved end)
      end
      if not resolved_root then
        workspace_choices[root] = previous
        automatic_choices[root] = previous_auto
        vim.notify("TypeScript LSP unavailable. Install it with :MasonInstall " .. name, vim.log.levels.WARN)
        return
      end
      for _, client in ipairs(vim.lsp.get_clients({ _uninitialized = true })) do
        if M.is_backend(client.name) and client.root_dir == root and client.name ~= name then
          for attached in pairs(client.attached_buffers) do
            vim.lsp.buf_detach_client(attached, client.id)
          end
          client:stop(1000)
        end
      end
      if not vim.lsp.is_enabled(name) then vim.lsp.enable(name) end
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if
          vim.api.nvim_buf_is_loaded(buf)
          and vim.bo[buf].buftype == ""
          and vim.tbl_contains(config.filetypes, vim.bo[buf].filetype)
        then
          discover(buf, function(buffer_root)
            if buffer_root ~= root then return end
            local client_config = vim.deepcopy(config)
            client_config.root_dir = resolved_root
            vim.lsp.start(client_config, { bufnr = buf, reuse_client = client_config.reuse_client })
          end)
        end
      end
      vim.notify(("TypeScript LSP set to %s for %s"):format(name, root))
    end)
  end

  vim.api.nvim_create_user_command("TypeScriptLspSelect", function(opts)
    local bufnr = vim.api.nvim_get_current_buf()
    if not vim.tbl_contains(vim.lsp.config.tsc.filetypes, vim.bo[bufnr].filetype) then
      vim.notify("Open a JavaScript or TypeScript file to choose its LSP", vim.log.levels.WARN)
      return
    end
    if opts.args ~= "" and not vim.tbl_contains(choices, opts.args) then
      vim.notify("Choose auto, tsc, or vtsls", vim.log.levels.WARN)
      return
    end
    local found = false
    discover(bufnr, function(root)
      found = true
      if opts.args ~= "" then
        select_server(bufnr, root, opts.args)
      else
        local selected = preference(root, bufnr)
        vim.ui.select(choices, {
          prompt = "TypeScript LSP",
          format_item = function(item) return item == selected and item .. " (current)" or item end,
        }, function(choice) select_server(bufnr, root, choice) end)
      end
    end)
    if not found then vim.notify("No TypeScript workspace for this file", vim.log.levels.WARN) end
  end, {
    nargs = "?",
    complete = function() return choices end,
    desc = "Choose the TypeScript LSP for this workspace",
  })
end

---Rename a TypeScript or JavaScript file and apply the server's import edits.
---@param client vim.lsp.Client
---@param bufnr integer
function M.rename_file(client, bufnr)
  local source = vim.api.nvim_buf_get_name(bufnr)
  if source == "" then return end

  vim.ui.input({ prompt = "Rename file to: ", default = source }, function(input)
    if not input or vim.trim(input) == "" then return end
    local target = vim.fs.normalize(vim.fs.abspath(input))
    if target == vim.fs.normalize(source) then return end

    local old_uri, new_uri = vim.uri_from_fname(source), vim.uri_from_fname(target)
    local method = "workspace/willRenameFiles"
    local params = { files = { { oldUri = old_uri, newUri = new_uri } } }
    if client.name == "vtsls" then
      method = "workspace/executeCommand"
      params = {
        command = "_typescript.renameFile",
        arguments = { { files = { { sourceUri = old_uri, targetUri = new_uri } } } },
      }
    end
    client:request(method, params, function(err, result)
      if err then
        notify("error_file_rename", err)
        return
      end
      if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_name(bufnr) ~= source then
        notify("error_file_rename", "The source buffer changed before rename completed")
        return
      end

      vim.fn.mkdir(vim.fs.dirname(target), "p")
      local ok, rename_error = require("core.files").rename_buffer_to(bufnr, target, {
        after_rename = function()
          if result then vim.lsp.util.apply_workspace_edit(result, client.offset_encoding) end
        end,
      })
      if ok then
        notify("file_renamed")
      else
        notify("error_disk_rename", rename_error)
      end
    end, bufnr)
  end)
end

function M.on_attach(client, bufnr)
  vim.keymap.set("n", "<leader>co", function()
    if client.name == "vtsls" then
      client:exec_cmd({
        command = "_typescript.organizeImports",
        arguments = { vim.api.nvim_buf_get_name(bufnr) },
      }, { bufnr = bufnr })
      return
    end
    vim.lsp.buf.code_action({
      context = { only = { "source.organizeImports" } },
      filter = function(_, client_id) return client_id == client.id end,
      apply = true,
    })
  end, { buf = bufnr, desc = "Organize Imports (TS/JS)" })
  if client.name == "vtsls" or client:supports_method("workspace/willRenameFiles", bufnr) then
    vim.keymap.set(
      "n",
      "<leader>cR",
      function() M.rename_file(client, bufnr) end,
      { buf = bufnr, desc = "Rename File & Update Imports" }
    )
  end
end

return M
