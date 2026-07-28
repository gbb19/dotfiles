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

---Open another workspace in an isolated nested Neovim TUI.
---@param path string
---@param root string
---@return table|nil terminal
function M.open_nvim(path, root)
  local executable = vim.v.progpath
  if type(executable) ~= "string" or executable == "" then
    executable = vim.fn.exepath("nvim")
  end
  if executable == "" then
    require("core.notify").notify("workspace_nested_nvim_failed", "nvim executable was not found", {
      title = "Workspace Security",
    })
    return nil
  end

  return Snacks.terminal.focus({ executable, path }, {
    cwd = root,
    interactive = true,
    auto_close = true,
    win = {
      position = "float",
      width = 0.96,
      height = 0.9,
      border = "rounded",
      title = " Isolated Neovim · " .. vim.fn.fnamemodify(root, ":~") .. " ",
      title_pos = "center",
      footer = " :q closes nested Neovim ",
      footer_pos = "center",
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
