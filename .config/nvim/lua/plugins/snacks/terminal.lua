-- Workspace-aware terminal entry point.

local M = {}
local ensure_unfixed_window = nil

---Prefer zsh when it is installed, otherwise preserve Neovim's configured shell.
---@param exepath? fun(name: string): string
---@param configured_shell? string
---@return string|string[]
function M.resolve_shell(exepath, configured_shell)
  exepath = exepath or vim.fn.exepath
  configured_shell = configured_shell or vim.o.shell
  local zsh = exepath("zsh")
  if zsh and zsh ~= "" then return { zsh } end
  return configured_shell
end

---Toggle a terminal whose shell starts in Neovim's current workspace.
function M.toggle()
  if not require("core.workspace_security").require_trusted("Workspace terminal") then return end
  if ensure_unfixed_window and vim.bo.buftype ~= "terminal" and not ensure_unfixed_window() then return end
  Snacks.terminal(nil, {
    cwd = vim.fn.getcwd(),
    shell = M.resolve_shell(),
    win = {
      position = "float",
      width = 0.9,
      height = 0.85,
      border = "rounded",
    },
  })
end

---@param opts? { ensure_unfixed_window?: function }
function M.setup(opts)
  ensure_unfixed_window = opts and opts.ensure_unfixed_window or nil
  vim.keymap.set({ "n", "t" }, "<leader>tt", M.toggle, { desc = "Toggle Workspace Terminal" })
  vim.api.nvim_create_user_command(
    "WorkspaceTerminal",
    M.toggle,
    { desc = "Toggle a terminal in Neovim's current workspace" }
  )
end

return M
