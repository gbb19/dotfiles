-- Kulala HTTP/GraphQL client configuration.

if not require("core.workspace_security").require_trusted("HTTP tooling") then return end

vim.pack.add({
  {
    src = "https://github.com/mistweaverco/kulala.nvim",
    version = vim.version.range("6"),
  },
})

local kulala = require("kulala")
local progress = require("plugins.kulala.progress")

kulala.setup({
  before_request = progress.before_request,
  kulala_core = {
    -- Let HTTP requests run until completion or manual cancellation.
    timeout = 0,
  },
  -- Keep warnings and errors, but suppress routine info messages such as
  -- "Loading environments…" that otherwise remain in the command line.
  debug = 2,
  default_env = "local",
  -- Upstream selection is applied in the source buffer; the project-level
  -- coordinator in plugins.kulala.environment owns the durable choice.
  environment_scope = "b",
  global_keymaps = false,
  session = {
    -- Workspace sessions own editor layouts; Kulala owns its environment map.
    -- Kulala runtime globals persist separately and its UI is rebuilt on use.
    restore = false,
  },
  treesitter = {
    enable = true,
    cli_path = "tree-sitter",
  },
  ui = {
    display_mode = "split",
    split_direction = "right",
    default_view = "body",
    show_request_summary = true,
    win_opts = {
      -- Kulala defaults response windows to indent folds. Keep response bodies
      -- expanded on open; users can still toggle folding locally with `zi`.
      wo = { foldenable = false },
    },
  },
  lsp = {
    enable = true,
    filetypes = {
      "http",
      "rest",
      "javascript",
      "typescript",
      "lua",
    },
    -- Prevent Kulala from attaching to ordinary application scripts.
    enforce_external_script_naming_convention = true,
    keymaps = false,
  },
})

progress.setup()
require("plugins.kulala.results").setup()
require("plugins.kulala.examples").setup()
require("plugins.kulala.buffers").setup()
require("plugins.kulala.environment").setup()

return {
  setup_buffer = require("plugins.kulala.buffers").setup_buffer,
}
