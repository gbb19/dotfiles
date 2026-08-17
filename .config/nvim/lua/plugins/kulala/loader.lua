-- Lightweight Kulala loader: file detection, lazy package activation, and the
-- one global action that must work before an HTTP buffer exists.

local M = {}
local configured = false

local function notify_load_error(err)
  require("core.notify").notify("config_kulala_failed", tostring(err), {
    title = "Kulala",
  })
end

---Load the configured Kulala package.
---@return table|nil module
function M.ensure_loaded()
  if not require("core.workspace_security").require_trusted("HTTP tooling") then return nil end
  local ok, module = pcall(require, "plugins.kulala")
  if not ok then
    notify_load_error(module)
    return nil
  end
  return module
end

local function open_scratchpad()
  if not require("core.workspace_security").require_trusted("HTTP tooling") then return end
  if not M.ensure_loaded() then return end

  -- Scratchpad buffers are created programmatically, so the normal
  -- BufReadPre path may not have initialized completion/LSP tooling yet.
  local lsp_ok, lsp_err = pcall(require, "plugins.lsp")
  if not lsp_ok then
    require("core.notify").notify("config_module_failed", "plugins.lsp: " .. tostring(lsp_err), {
      title = "Kulala",
    })
  end

  require("kulala").scratchpad()
end

function M.setup()
  if configured then return end
  configured = true

  vim.filetype.add({
    extension = {
      http = "http",
      rest = "rest",
    },
  })

  vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = vim.api.nvim_create_augroup("LazyKulala", { clear = true }),
    pattern = {
      "*.http",
      "*.rest",
      "*.http.js",
      "*.http.ts",
      "*.http.lua",
    },
    callback = function(args)
      if not require("core.workspace_security").is_buffer_allowed(args.buf) then return end
      M.ensure_loaded()
    end,
  })

  vim.keymap.set("n", "<leader>kb", open_scratchpad, {
    desc = "Kulala: Open Scratchpad",
  })
end

return M
