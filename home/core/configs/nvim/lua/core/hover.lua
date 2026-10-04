-- Shared lifecycle for documentation-style floating windows.

local M = {}
local registered = {}
local MAX_WIDTH = 80

local function valid_win(win) return type(win) == "number" and vim.api.nvim_win_is_valid(win) end

local function win_var(win, name)
  if not valid_win(win) then return nil end
  local ok, value = pcall(vim.api.nvim_win_get_var, win, name)
  return ok and value or nil
end

local function current_tab_contains(win)
  return valid_win(win) and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage()
end

---@param max_width? integer
---@return integer
function M.width_limit(max_width) return math.min(max_width or MAX_WIDTH, math.max(1, vim.o.columns - 4)) end

---@param opts? vim.lsp.util.open_floating_preview.Opts
---@return vim.lsp.util.open_floating_preview.Opts
function M.options(opts)
  return vim.tbl_extend("force", {
    border = "rounded",
    max_width = M.width_limit(),
    max_height = math.max(1, vim.o.lines - vim.o.cmdheight - 4),
    wrap = true,
  }, opts or {})
end

---@param win integer
---@param max_width? integer
---@return boolean constrained
function M.constrain(win, max_width)
  if not valid_win(win) then return false end
  if not registered[win] and win_var(win, "textDocument/hover") == nil then return false end

  local width_limit = M.width_limit(max_width)
  if vim.api.nvim_win_get_width(win) > width_limit then vim.api.nvim_win_set_width(win, width_limit) end
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].breakindent = true
  return true
end

local function close_registered(win)
  local entry = registered[win]
  if not entry then return false end
  registered[win] = nil

  local was_current = valid_win(win) and vim.api.nvim_get_current_win() == win
  if entry.close then pcall(entry.close) end
  if valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end

  if was_current and valid_win(entry.source_win) and current_tab_contains(entry.source_win) then
    pcall(vim.api.nvim_set_current_win, entry.source_win)
  end
  return true
end

local function close_native_hover(win)
  if not valid_win(win) then return false end
  if win_var(win, "textDocument/hover") == nil then return false end
  pcall(vim.api.nvim_win_close, win, true)
  return true
end

local function close_blame(win)
  if not valid_win(win) or win_var(win, "gitsigns_preview") ~= "blame" then return false end
  pcall(vim.api.nvim_win_close, win, true)
  return true
end

---Register a custom hover window so it can be closed from its source window.
---@param win integer
---@param opts? { source_win?: integer, source_buf?: integer, close?: fun() }
---@return integer win
function M.register(win, opts)
  if not valid_win(win) then return win end
  opts = opts or {}

  local existing = registered[win]
  if existing then
    existing.close = opts.close or existing.close
    return win
  end

  local source_win = opts.source_win
  if not valid_win(source_win) then source_win = vim.api.nvim_get_current_win() end
  local source_buf = opts.source_buf
  if type(source_buf) ~= "number" and valid_win(source_win) then source_buf = vim.api.nvim_win_get_buf(source_win) end

  registered[win] = {
    source_win = source_win,
    source_buf = source_buf,
    close = opts.close,
  }
  M.constrain(win)
  return win
end

---Open the native LSP hover with the shared responsive sizing policy.
---@param opts? vim.lsp.buf.hover.Opts
function M.lsp(opts) vim.lsp.buf.hover(M.options(opts)) end

---Open and register an LSP-style hover preview.
---@param contents string[]
---@param syntax string
---@param opts? vim.lsp.util.open_floating_preview.Opts
---@return integer float_buf
---@return integer float_win
function M.open_floating_preview(contents, syntax, opts)
  local source_win = vim.api.nvim_get_current_win()
  local source_buf = vim.api.nvim_get_current_buf()
  opts = M.options(vim.tbl_extend("force", { focus_id = "textDocument/hover" }, opts or {}))
  local float_buf, float_win = vim.lsp.util.open_floating_preview(contents, syntax, opts)
  M.register(float_win, { source_win = source_win, source_buf = source_buf })
  return float_buf, float_win
end

---Close the hover related to the current source/popup context.
---@param win? integer Explicit registered hover window to close.
---@return boolean closed
function M.close(win)
  if win then
    if close_registered(win) then return true end
    return close_native_hover(win) or close_blame(win)
  end

  local current_win = vim.api.nvim_get_current_win()
  local current_buf = vim.api.nvim_get_current_buf()
  local closed = close_registered(current_win)

  local candidates = vim.api.nvim_tabpage_list_wins(0)
  for _, candidate in ipairs(candidates) do
    local entry = registered[candidate]
    if entry and (entry.source_win == current_win or entry.source_buf == current_buf) then
      closed = close_registered(candidate) or closed
    end
  end

  for _, candidate in ipairs(candidates) do
    local hover_source = win_var(candidate, "textDocument/hover")
    if candidate == current_win or hover_source == current_buf then closed = close_native_hover(candidate) or closed end
  end

  -- Gitsigns allows only one popup with the "blame" id, but does not expose
  -- its source window. Restrict the lookup to the current tabpage.
  for _, candidate in ipairs(candidates) do
    closed = close_blame(candidate) or closed
  end

  return closed
end

local lifecycle_group = vim.api.nvim_create_augroup("UserHoverLifecycle", { clear = true })
vim.api.nvim_create_autocmd("WinClosed", {
  group = lifecycle_group,
  callback = function(args) registered[tonumber(args.match)] = nil end,
  desc = "Forget closed hover windows",
})

vim.api.nvim_create_autocmd({ "WinNew", "WinScrolled", "VimResized" }, {
  group = lifecycle_group,
  callback = function()
    vim.schedule(function()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        M.constrain(win)
      end
    end)
  end,
  desc = "Keep hover windows responsive and wrapped",
})

M._test = {
  registered = function(win) return registered[win] end,
}

return M
