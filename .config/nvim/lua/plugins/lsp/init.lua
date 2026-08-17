-- LSP entry point: package registration and native server orchestration.
if not require("core.workspace_security").require_trusted("LSP") then return end

local languages = require("languages")
local utils = require("core.notify")
local lsp_root = require("plugins.lsp.root")

vim.env.PATH = require("plugins.lsp.path").with_mason_bin(vim.env.PATH)

vim.pack.add({
  "https://github.com/neovim/nvim-lspconfig",
  { src = "https://github.com/Saghen/blink.cmp", version = vim.version.range("1") },
  "https://github.com/williamboman/mason.nvim",
  "https://github.com/williamboman/mason-lspconfig.nvim",
  "https://github.com/folke/lazydev.nvim",
})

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

local capabilities = blink_ok
    and blink.get_lsp_capabilities()
  or vim.lsp.protocol.make_client_capabilities()

local function get_executable(resolved)
  local cmd = resolved and resolved.cmd
  if type(cmd) == "table" then return cmd[1] end
  if type(cmd) == "string" then return cmd end
end

for _, server in ipairs(languages.lsp_servers) do
  local ok, config = pcall(require, "plugins.lsp.servers." .. server)
  local server_opts = ok and config or {}
  server_opts.capabilities = vim.tbl_deep_extend(
    "force",
    capabilities,
    server_opts.capabilities or {}
  )
  vim.lsp.config(server, server_opts)

  -- LSP servers generally expect file:// documents. Diffview revision/index
  -- buffers retain the source filetype and writable index buffers even use
  -- buftype="", so protect every current and future server at one boundary.
  local resolved = vim.lsp.config[server]
  vim.lsp.config(server, { root_dir = lsp_root.guard(resolved) })

  local executable = get_executable(vim.lsp.config[server])
  if executable == nil or vim.fn.executable(executable) == 1 then
    vim.lsp.enable(server)
  end
end

require("plugins.lsp.attach").setup()
require("plugins.lsp.diagnostics").setup(utils)
