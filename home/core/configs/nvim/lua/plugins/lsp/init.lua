-- LSP entry point: package registration and native server orchestration.
if not require("core.workspace_security").require_trusted("LSP") then return end

local languages = require("languages")
local utils = require("core.notify")
local lsp_root = require("plugins.lsp.root")

vim.env.PATH = require("plugins.lsp.path").with_mason_bin(vim.env.PATH)

require("core.packages").add("lsp")

if vim.bo.filetype == "sql" then pcall(require, "plugins.database") end

local lazydev_ok, lazydev = pcall(require, "lazydev")
if lazydev_ok then
  lazydev.setup({
    library = {
      { path = "${3rd}/luv/library", words = { "vim%.uv" } },
    },
  })
else
  utils.notify("config_completion_failed", "lazydev: " .. tostring(lazydev), { title = "Neovim config" })
end

local blink_ok, blink = pcall(require, "blink.cmp")
if blink_ok then
  require("plugins.lsp.completion").setup(blink)
else
  utils.notify("config_completion_failed", tostring(blink), { title = "Neovim config" })
end

require("plugins.lsp.mason").setup(utils)

local capabilities = blink_ok and blink.get_lsp_capabilities() or vim.lsp.protocol.make_client_capabilities()
local typescript = require("plugins.lsp.typescript")
-- The upstream vtsls resolver finds the workspace without probing executables.
local typescript_root = lsp_root.guard(vim.lsp.config.vtsls)

local function get_executable(resolved)
  local cmd = resolved and resolved.cmd
  if type(cmd) == "table" then return cmd[1] end
  if type(cmd) == "string" then return cmd end
end

for _, server in ipairs(languages.lsp_servers) do
  local ok, config = pcall(require, "plugins.lsp.servers." .. server)
  local server_opts = ok and config or {}
  server_opts.capabilities = vim.tbl_deep_extend("force", capabilities, server_opts.capabilities or {})
  vim.lsp.config(server, server_opts)

  -- LSP servers generally expect file:// documents. Diffview revision/index
  -- buffers retain the source filetype and writable index buffers even use
  -- buftype="", so protect every current and future server at one boundary.
  local resolved = vim.lsp.config[server]
  local root_dir = lsp_root.guard(resolved)
  if typescript.is_backend(server) then root_dir = typescript.root_for(server, typescript_root, root_dir) end
  -- Keep upstream root and command callbacks from the same config load.
  -- Some servers, such as tsc, pass the resolved executable through shared state.
  vim.lsp.config(server, { root_dir = root_dir, cmd = resolved.cmd })

  local executable = get_executable(vim.lsp.config[server])
  if executable == nil or vim.fn.executable(executable) == 1 then vim.lsp.enable(server) end
end

typescript.setup(typescript_root)
require("plugins.lsp.attach").setup()
require("plugins.lsp.diagnostics").setup(utils)
