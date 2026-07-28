-- Trusted-workspace entry point for Debug Adapter Protocol tooling.

if not require("core.workspace_security").require_trusted("Debugging") then return end

vim.pack.add({
  "https://github.com/mfussenegger/nvim-dap",
  "https://github.com/rcarriga/nvim-dap-ui",
  "https://github.com/nvim-neotest/nvim-nio",
  "https://github.com/theHamsta/nvim-dap-virtual-text",
})

local dap_ok, dap = pcall(require, "dap")
if not dap_ok then return end

require("plugins.dap.integrations").setup()
require("plugins.dap.node").setup(dap)

local dapui_ok, dapui = pcall(require, "dapui")
if dapui_ok then require("plugins.dap.ui").setup(dap, dapui) end

local virtual_text_ok, virtual_text = pcall(require, "nvim-dap-virtual-text")
if virtual_text_ok then require("plugins.dap.virtual_text").setup(virtual_text) end
