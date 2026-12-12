-- Workspace-aware terminal entry point.

local M = {}
local ensure_unfixed_window = nil

---Prefer zsh on Unix when installed; preserve Neovim's configured shell on Windows.
---@param exepath? fun(name: string): string
---@param configured_shell? string
---@param is_windows? boolean
---@return string|string[]
function M.resolve_shell(exepath, configured_shell, is_windows)
  exepath = exepath or vim.fn.exepath
  configured_shell = configured_shell or vim.o.shell
  if is_windows == nil then is_windows = vim.fn.has("win32") == 1 end
  if is_windows then return configured_shell end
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
  if type(executable) ~= "string" or executable == "" then executable = vim.fn.exepath("nvim") end
  if executable == "" then
    require("core.notify").notify("workspace_nested_nvim_failed", "nvim executable was not found", {
      title = "Workspace Security",
    })
    return nil
  end

  return Snacks.terminal.focus({ executable, path }, {
    cwd = root,
    env = { NVIM_WORKSPACE_ISOLATED_FILE = path },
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

---Stop terminal jobs before Neovim exits.
---
---A terminal job is normally cleaned up when its buffer is closed, but an
---outer Neovim can be terminated by its tmux pane disappearing before Snacks
---gets a chance to close those buffers. In that case a nested Neovim (or a
---shell command running in a workspace terminal) can outlive the editor.
function M.stop_jobs()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buftype == "terminal" then
      local job = tonumber(vim.b[bufnr].terminal_job_id)
      if job then
        local ok, status = pcall(vim.fn.jobwait, { job }, 0)
        if not ok or not status or status[1] == -1 then pcall(vim.fn.jobstop, job) end
      end
    end
  end
end

---@param opts? { ensure_unfixed_window?: function }
function M.setup(opts)
  ensure_unfixed_window = opts and opts.ensure_unfixed_window or nil
  local group = vim.api.nvim_create_augroup("WorkspaceTerminalLifecycle", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = M.stop_jobs,
    desc = "Stop terminal jobs before Neovim exits",
  })
  vim.keymap.set({ "n", "t" }, "<leader>tt", M.toggle, { desc = "Toggle Workspace Terminal" })
  vim.api.nvim_create_user_command(
    "WorkspaceTerminal",
    M.toggle,
    { desc = "Toggle a terminal in Neovim's current workspace" }
  )
end

return M
