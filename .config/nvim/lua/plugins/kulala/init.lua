-- Kulala HTTP/GraphQL client configuration.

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
  default_env = "local",
  environment_scope = "b",
  global_keymaps = false,
  session = {
    -- auto-session owns editor sessions. Kulala runtime globals are persisted
    -- separately by kulala-core and do not require UI/session restoration.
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
require("plugins.kulala.buffers").setup()
require("plugins.kulala.environment").setup()

return {
  setup_buffer = require("plugins.kulala.buffers").setup_buffer,
}
