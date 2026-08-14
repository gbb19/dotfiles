local M = {}
local document_highlight_guarded = false
local location_picker = require("plugins.lsp.picker")

---@param handler lsp.Handler
---@return lsp.Handler
function M.valid_buffer_handler(handler)
  return function(err, result, ctx, config)
    local bufnr = type(ctx) == "table" and ctx.bufnr or nil
    -- Responses can arrive after workspace-tab cleanup has wiped their source
    -- buffer. Neovim 0.12's default documentHighlight handler assumes the id
    -- is still valid and otherwise throws from a scheduled callback.
    if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then return end
    return handler(err, result, ctx, config)
  end
end

function M.disable_formatting_if_conform(client, bufnr)
  local conform_ok, conform = pcall(require, "conform")
  if not conform_ok then return false end

  for _, formatter in ipairs(conform.list_formatters(bufnr) or {}) do
    if formatter.available then
      -- Formatting capability belongs to the shared client and must remain
      -- immutable. Conform's invocation-time arbitration receives the target
      -- buffer instead (see format_buffer below).
      return true
    end
  end
  return false
end

---Format one buffer without mutating capabilities on a shared LSP client.
---@param bufnr? integer
---@param opts? table
function M.format_buffer(bufnr, opts)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  opts = vim.tbl_extend("force", { async = true }, opts or {})
  local conform_ok, conform = pcall(require, "conform")
  if not conform_ok then
    return vim.lsp.buf.format(vim.tbl_extend("force", opts, { bufnr = bufnr }))
  end
  opts.bufnr = bufnr
  opts.lsp_format = M.disable_formatting_if_conform(nil, bufnr) and "never" or "fallback"
  return conform.format(opts)
end

function M.enable_inlay_hints(client, bufnr)
  -- Inlay hints must not gate LSP attach or completion. Environment activation
  -- is asynchronous, so retry the hint request without touching Kulala's
  -- parser/global environment from inside LspAttach.
  local function enable()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.lsp.inlay_hint.enable(true, { bufnr = bufnr }) end
  end
  enable()
  if client.name == "kulala-core-lsp" then vim.defer_fn(enable, 750) end
end

local function jump_to_item(item)
  require("core.layout").jump_to_normal_window()
  vim.cmd("normal! m'")
  vim.cmd("edit " .. vim.fn.fnameescape(item.filename))
  vim.api.nvim_win_set_cursor(0, { item.lnum, item.col - 1 })
end

function M.type_definition()
  vim.lsp.buf.type_definition({
    on_list = function(options)
      local items = options.items
      local has_custom = false

      if #items > 1 then
        local filtered = {}
        for _, item in ipairs(items) do
          local filename = item.filename
          if filename and not filename:match("node_modules") and not filename:match("lib%..*%.d%.ts") then
            filtered[#filtered + 1] = item
          end
        end
        if #filtered > 0 then
          items = filtered
          has_custom = true
        end
      else
        local filename = items[1] and items[1].filename
        has_custom = filename
          and not filename:match("node_modules")
          and not filename:match("lib%..*%.d%.ts")
          or false
      end

      if #items == 1 then
        jump_to_item(items[1])
      elseif #items > 1 then
        if not has_custom then
          jump_to_item(items[1])
        else
          vim.fn.setqflist({}, " ", {
            title = options.title,
            items = items,
            context = options.context,
          })
          vim.schedule(location_picker.qflist)
        end
      end
    end,
  })
end

local function on_attach(ev)
  local opts = { buffer = ev.buf }
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if not client then return end

  M.enable_inlay_hints(client, ev.buf)

  if client.name ~= "graphql" then
    vim.keymap.set(
      "n",
      "gd",
      location_picker.definitions,
      vim.tbl_extend("force", opts, { desc = "Go to Definition" })
    )
  end
  vim.keymap.set("n", "gy", M.type_definition, vim.tbl_extend("force", opts, { desc = "Go to Type Definition" }))
  if client.name ~= "graphql" then
    vim.keymap.set(
      "n",
      "gr",
      location_picker.references,
      vim.tbl_extend("force", opts, { desc = "Go to References" })
    )
  end
  vim.keymap.set(
    "n",
    "gi",
    location_picker.implementations,
    vim.tbl_extend("force", opts, { desc = "Go to Implementation" })
  )

  local ft = vim.bo[ev.buf].filetype
  if client.name == "kulala-core-lsp" then
    vim.keymap.set("n", "K", require("plugins.kulala.graphql").hover, vim.tbl_extend("force", opts, {
      desc = "Kulala: GraphQL Field Documentation",
    }))
  elseif client.name ~= "graphql" and ft ~= "sql" and ft ~= "database_result" then
    vim.keymap.set("n", "K", function()
      require("core.hover").lsp({ border = "rounded" })
    end, vim.tbl_extend("force", opts, { desc = "Hover Documentation" }))
  end
  vim.keymap.set("n", "<leader>cr", vim.lsp.buf.rename, vim.tbl_extend("force", opts, { desc = "Rename Symbol" }))
  vim.keymap.set("n", "<leader>ca", vim.lsp.buf.code_action, vim.tbl_extend("force", opts, { desc = "Code Action" }))
  vim.keymap.set("n", "<leader>ci", function()
    local enabled = vim.lsp.inlay_hint.is_enabled({ bufnr = 0 })
    vim.lsp.inlay_hint.enable(not enabled, { bufnr = 0 })
  end, vim.tbl_extend("force", opts, { desc = "Toggle Inlay Hints" }))
  vim.keymap.set("n", "<leader>cs", "<cmd>lsp restart<CR>", vim.tbl_extend("force", opts, {
    desc = "Restart LSP Server",
  }))

  local ok, server_config = pcall(require, "plugins.lsp.servers." .. client.name)
  if ok and server_config.on_attach then server_config.on_attach(client, ev.buf) end
end

function M.setup()
  if not document_highlight_guarded then
    local method = "textDocument/documentHighlight"
    local handler = vim.lsp.handlers[method]
    if type(handler) == "function" then
      vim.lsp.handlers[method] = M.valid_buffer_handler(handler)
      document_highlight_guarded = true
    end
  end

  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("UserLspConfig", {}),
    callback = on_attach,
  })
end

return M
