-- Track startup start time (must be at the absolute top)
_G.startup_start_time = vim.uv.hrtime()

-- Load core configurations
require("core.options")
local workspace_security = require("core.workspace_security")
workspace_security.initialize({
  test_trusted = vim.g.workspace_security_test_trusted == true,
})
require("core.git.worktrees").capture_session_restore_request()
local project_config = require("core.project_config")
if workspace_security.is_trusted() then project_config.load_trusted() end
require("core.keymaps")
require("core.commands")
require("core.autocmds")
require("core.ui")
require("core.layout").setup()

-- Load plugins
require("plugins.theme")
require("plugins.snacks")
require("plugins.lualine")
workspace_security.setup()
project_config.setup()
-- nvim-treesitter's current rewrite does not support lazy loading.
if workspace_security.is_trusted() then require("plugins.treesitter") end
-- Register HTTP file detection and the on-demand Kulala loader before
-- BufReadPre so its LSP hooks exist by the time FileType fires.
require("plugins.kulala.loader").setup()

-- Lazy load file-buffer tooling on first file buffer read/create
vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
  group = vim.api.nvim_create_augroup("LazyFileTooling", { clear = true }),
  callback = function()
    local modules = {
      "plugins.fidget",
      "plugins.bufferline",
      "plugins.surround",
    }
    if workspace_security.is_trusted() then
      vim.list_extend(modules, {
        "plugins.conform",
        "plugins.gitsigns",
        "plugins.lsp",
        "plugins.treesitter-context",
      })
    end
    for _, module in ipairs(modules) do
      local ok, err = pcall(require, module)
      if not ok then
        require("core.utils").notify("config_module_failed", module .. ": " .. tostring(err), { title = "Neovim config" })
      end
    end
  end,
  once = true,
})

-- Lazy load insert-mode helpers only when editing starts
vim.api.nvim_create_autocmd("InsertEnter", {
  group = vim.api.nvim_create_augroup("LazyInsertTooling", { clear = true }),
  callback = function()
    require("plugins.autopairs")
  end,
  once = true,
})

-- Lazy load color highlighting only for frontend filetypes
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("LazyColorizer", { clear = true }),
  pattern = { "css", "scss", "sass", "html", "javascriptreact", "typescriptreact", "vue", "svelte", "less" },
  callback = function(args)
    if not workspace_security.is_buffer_allowed(args.buf) then return end
    require("plugins.colorizer")
  end,
  once = true,
})

-- Lazy load database tooling only for SQL files
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("LazyDatabase", { clear = true }),
  pattern = "sql",
  callback = function(args)
    if not workspace_security.is_buffer_allowed(args.buf) then return end
    require("plugins.database")
  end,
  once = true,
})

-- Lazy load markdown rendering only for markdown files
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("LazyMarkdown", { clear = true }),
  pattern = "markdown",
  callback = function(args)
    if not workspace_security.is_buffer_allowed(args.buf) then return end
    require("plugins.render-markdown")
  end,
  once = true,
})
-- Lazy load which-key after UI starts up (simulates VeryLazy)
vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("LazyWhichKey", { clear = true }),
  callback = function()
    vim.schedule(function()
      require("plugins.which-key")
    end)
  end,
  once = true,
})

-- Load session commands after the first screen is ready
vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("LazySession", { clear = true }),
  callback = function()
    if workspace_security.is_trusted() then require("plugins.auto-session") end
  end,
  once = true,
})
