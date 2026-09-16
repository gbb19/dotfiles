-- Track startup start time (must be at the absolute top)
_G.startup_start_time = vim.uv.hrtime()

-- Load core configurations
require("core.options")
local workspace_security = require("core.workspace_security")
workspace_security.initialize({
  test_trusted = vim.g.workspace_security_test_trusted == true,
})
local worktrees = require("core.git.worktrees")
worktrees.capture_session_restore_request()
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
local restore_workspace_session = worktrees.take_session_restore_request()
if restore_workspace_session and workspace_security.is_trusted() then
  vim.schedule(function() require("core.workspace_session").restore() end)
end
-- nvim-treesitter's current rewrite does not support lazy loading.
if workspace_security.is_trusted() then require("plugins.treesitter") end
-- Register HTTP file detection and the on-demand Kulala loader before
-- BufReadPre so its LSP hooks exist by the time FileType fires.
require("plugins.kulala.loader").setup()
local lazy_filetype = require("core.lazy_filetype")
-- Lazy load file-buffer tooling on first file buffer read/create
local file_tooling_loaded = false
vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
  group = vim.api.nvim_create_augroup("LazyFileTooling", { clear = true }),
  callback = function()
    local bufnr = vim.api.nvim_get_current_buf()
    local security = require("core.workspace_security")
    if
      file_tooling_loaded
      or vim.b[bufnr].workspace_security_internal == true
      or not security.is_buffer_allowed(bufnr)
    then
      return
    end
    file_tooling_loaded = true
    local modules = {
      "plugins.fidget",
      "plugins.bufferline",
      "plugins.spider",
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
        require("core.notify").notify(
          "config_module_failed",
          module .. ": " .. tostring(err),
          { title = "Neovim config" }
        )
      end
    end
  end,
})

-- Lazy load insert-mode helpers only when editing starts
vim.api.nvim_create_autocmd("InsertEnter", {
  group = vim.api.nvim_create_augroup("LazyInsertTooling", { clear = true }),
  callback = function() require("plugins.autopairs") end,
  once = true,
})

-- Lazy load color highlighting only for frontend filetypes
lazy_filetype.setup({
  group = vim.api.nvim_create_augroup("LazyColorizer", { clear = true }),
  pattern = { "css", "scss", "sass", "html", "javascriptreact", "typescriptreact", "vue", "svelte", "less" },
  allowed = workspace_security.is_buffer_allowed,
  load = function() require("plugins.colorizer") end,
  on_error = function(err)
    require("core.notify").notify(
      "config_module_failed",
      "plugins.colorizer: " .. tostring(err),
      { title = "Neovim config" }
    )
  end,
})

-- Lazy load database tooling only for SQL files
lazy_filetype.setup({
  group = vim.api.nvim_create_augroup("LazyDatabase", { clear = true }),
  pattern = "sql",
  allowed = workspace_security.is_buffer_allowed,
  load = function() require("plugins.database") end,
  on_error = function(err)
    require("core.notify").notify(
      "config_module_failed",
      "plugins.database: " .. tostring(err),
      { title = "Neovim config" }
    )
  end,
})

-- Lazy load markdown rendering only for markdown files
lazy_filetype.setup({
  group = vim.api.nvim_create_augroup("LazyMarkdown", { clear = true }),
  pattern = "markdown",
  allowed = workspace_security.is_buffer_allowed,
  load = function() require("plugins.render-markdown") end,
  on_error = function(err)
    require("core.notify").notify(
      "config_module_failed",
      "plugins.render-markdown: " .. tostring(err),
      { title = "Neovim config" }
    )
  end,
})
-- Lazy load which-key after UI starts up (simulates VeryLazy)
vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("LazyWhichKey", { clear = true }),
  callback = function()
    vim.schedule(function() require("plugins.which-key") end)
  end,
  once = true,
})
