local M = {}

vim.api.nvim_create_autocmd("TextYankPost", {
  group = vim.api.nvim_create_augroup("HighlightYank", { clear = true }),
  callback = function()
    vim.highlight.on_yank({
      higroup = "IncSearch",
      timeout = 150,
    })
  end,
})

local ui_leave_generation = 0
local exit_requested = false
local grace_ms = 250

local function buffer_is_relevant(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then return false end
  if not vim.bo[bufnr].modified then return false end
  -- Unlisted scratch/picker buffers are transient UI state. Listed buffers,
  -- regular hidden buffers, and terminal buffers are all relevant to a clean
  -- orphan-server shutdown and must block it.
  return vim.bo[bufnr].buflisted or vim.bo[bufnr].buftype == "" or vim.bo[bufnr].buftype == "terminal"
end

function M.modified_buffers()
  local modified = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if buffer_is_relevant(bufnr) then modified[#modified + 1] = bufnr end
  end
  return modified
end

function M.has_modified_buffers()
  return #M.modified_buffers() > 0
end

local function cancel_pending_exit()
  ui_leave_generation = ui_leave_generation + 1
end

local function can_clean_exit(generation)
  if generation ~= ui_leave_generation then return false end
  if vim.v.exiting ~= 0 or exit_requested then return false end
  if #vim.api.nvim_list_uis() > 0 then return false end
  return not M.has_modified_buffers()
end

function M.schedule_orphan_exit()
  ui_leave_generation = ui_leave_generation + 1
  local generation = ui_leave_generation
  vim.defer_fn(function()
    if not can_clean_exit(generation) then return end
    -- A normal quit preserves Neovim's modified-buffer guard. We have already
    -- checked all loaded buffers, but keeping this command non-bang protects
    -- against a buffer becoming modified during the grace window.
    exit_requested = true
    local ok = pcall(vim.cmd, "qa")
    if not ok then exit_requested = false end
  end, grace_ms)
end

-- A built-in TUI is a separate client process on Neovim 0.12+. When its tmux
-- pane disappears, give a reconnecting UI a short grace window, then cleanly
-- terminate an otherwise clean embedded server. Never use qa!: unsaved text
-- must survive a terminal/tmux disconnect.
vim.api.nvim_create_autocmd("UILeave", {
  group = vim.api.nvim_create_augroup("WorkspaceProcessLifecycle", { clear = true }),
  callback = function()
    M.schedule_orphan_exit()
  end,
  desc = "Exit a clean embedded Neovim server after its last UI disconnects",
})

vim.api.nvim_create_autocmd("UIEnter", {
  group = vim.api.nvim_create_augroup("WorkspaceProcessLifecycleReconnect", { clear = true }),
  callback = cancel_pending_exit,
  desc = "Cancel orphan-server cleanup when a UI reconnects",
})

vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "TermClose" }, {
  group = vim.api.nvim_create_augroup("AutoReloadFiles", { clear = true }),
  callback = function()
    if vim.o.buftype == "" then vim.cmd("checktime") end
    if package.loaded["gitsigns"] and require("core.workspace_security").is_buffer_allowed(0) then
      pcall(function() require("gitsigns").refresh() end)
    end
    if package.loaded["lualine"] then
      pcall(function() require("lualine").refresh() end)
    end
  end,
})

M._test = {
  can_clean_exit = can_clean_exit,
  cancel_pending_exit = cancel_pending_exit,
  state = function()
    return { generation = ui_leave_generation, exit_requested = exit_requested }
  end,
}

return M
