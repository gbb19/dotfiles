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
local upstream = require("plugins.kulala.upstream")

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

-- A cancelled kulala-core process can finish with no JSON on stdout.  The
-- upstream logger turns that into "invalid kulala-core run output" even though
-- the user explicitly stopped the request.  Filter only that cancellation
-- race; real Kulala errors continue to use the normal logger.
do
  local logger = require("kulala.logger")
  if not logger._nvim_config_kulala_cancel_guard then
    local log_error = logger.error
    logger.error = function(message, ...)
      if upstream.consume_cancelled_error(message) then return end
      return log_error(message, ...)
    end
    logger._nvim_config_kulala_cancel_guard = true
  end
end

-- Kulala's run callback opens the response view before after_request fires.
-- Suppress that one synthetic cancellation response at the source so it does
-- not flash onscreen before our cleanup callback can run.
do
  local ui = require("kulala.ui")
  if not ui._nvim_config_cancel_view_guard then
    local open_default_view = ui.open_default_view
    ui.open_default_view = function(...)
      if upstream.suppress_cancelled_ui() then return end
      return open_default_view(...)
    end
    ui._nvim_config_cancel_view_guard = true
  end
end

progress.setup()
require("plugins.kulala.results").setup()
require("plugins.kulala.examples").setup()
require("plugins.kulala.buffers").setup()
require("plugins.kulala.environment").setup()

return {
  setup_buffer = require("plugins.kulala.buffers").setup_buffer,
}
