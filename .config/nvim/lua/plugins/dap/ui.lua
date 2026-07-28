local M = {}

local signs = {
  DapBreakpoint = { text = "🔴", texthl = "DiagnosticError", linehl = "", numhl = "" },
  DapBreakpointCondition = { text = "🟡", texthl = "DiagnosticWarn", linehl = "", numhl = "" },
  DapLogPoint = { text = "💬", texthl = "DiagnosticInfo", linehl = "", numhl = "" },
  DapStopped = { text = "▶️", texthl = "DiagnosticOK", linehl = "Visual", numhl = "" },
  DapBreakpointRejected = { text = "🚫", texthl = "DiagnosticError", linehl = "", numhl = "" },
}

---@param dap table
---@param dapui table
function M.setup(dap, dapui)
  dapui.setup({
    controls = {
      element = "repl",
      enabled = true,
      icons = {
        disconnect = "",
        pause = "",
        play = "",
        run_last = "",
        step_back = "",
        step_into = "",
        step_out = "",
        step_over = "",
        terminate = "",
      },
    },
    expand_lines = true,
    floating = {
      border = "rounded",
      mappings = {
        close = { "q", "<Esc>" },
      },
    },
    layouts = {
      {
        elements = {
          { id = "scopes", size = 0.70 },
          { id = "stacks", size = 0.30 },
        },
        position = "left",
        size = 45,
      },
      {
        elements = {
          { id = "repl", size = 0.45 },
          { id = "console", size = 0.35 },
          { id = "breakpoints", size = 0.20 },
        },
        position = "bottom",
        size = 10,
      },
    },
  })

  dap.listeners.before.attach.dapui_config = function()
    dapui.open()
  end
  dap.listeners.before.launch.dapui_config = function()
    dapui.open()
  end
  dap.listeners.before.event_terminated.dapui_config = function()
    dapui.close()
  end
  dap.listeners.before.event_exited.dapui_config = function()
    dapui.close()
  end

  for name, definition in pairs(signs) do
    vim.fn.sign_define(name, definition)
  end
end

return M
