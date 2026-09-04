-- Guard Bufferline actions from replacing plugin-owned or winfixbuf windows.

local M = {}
local history = {}

local function allowed(bufnr, win)
  if type(bufnr) ~= "number" or bufnr < 0 or not vim.api.nvim_buf_is_valid(bufnr) then return false end
  local tabpage = win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) or nil
  return vim.bo[bufnr].buflisted and require("core.workspace_tabs").buffer_belongs(bufnr, tabpage)
end

local function history_allowed(bufnr, win)
  if not allowed(bufnr, win) then return false end
  local filetype = vim.bo[bufnr].filetype
  return vim.bo[bufnr].buftype == "" and filetype ~= "database_result" and filetype ~= "kulala_result"
end

local function seed_window(win)
  if not vim.api.nvim_win_is_valid(win) or history[win] then return end
  local bufnr = vim.api.nvim_win_get_buf(win)
  history[win] = { current = history_allowed(bufnr, win) and bufnr or nil }
end

local function current_history()
  local win = vim.api.nvim_get_current_win()
  seed_window(win)
  return history[win]
end

local function forget_buffer(bufnr)
  for _, state in pairs(history) do
    if state.current == bufnr then state.current = nil end
    if state.previous == bufnr then state.previous = nil end
  end
end

local function normal_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].buflisted then return false end
  local filetype = vim.bo[bufnr].filetype
  return vim.bo[bufnr].buftype == "" and filetype ~= "database_result" and filetype ~= "kulala_result"
end

local function visible_in_tab(bufnr, tabpage)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.api.nvim_win_get_buf(win) == bufnr then return true end
  end
  return false
end

local function replacement_for(tabpage, target)
  local tabs = require("core.workspace_tabs")
  local root = tabs.root(tabpage)
  local candidates = {}
  for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
    local bufnr = info.bufnr
    if bufnr ~= target and normal_buffer(bufnr) then
      local buffer_root = tabs.buffer_root(bufnr)
      -- An unnamed buffer without an assigned root is only eligible while it
      -- is already visible in this tab. This keeps scratch buffers from being
      -- treated as process-global replacements.
      if buffer_root == root or (buffer_root == nil and visible_in_tab(bufnr, tabpage)) then
        candidates[#candidates + 1] = info
      end
    end
  end
  table.sort(candidates, function(a, b) return (a.lastused or 0) > (b.lastused or 0) end)
  if candidates[1] then return candidates[1].bufnr, false end

  local scratch = vim.api.nvim_create_buf(true, false)
  if root then vim.b[scratch].workspace_security_root = root end
  return scratch, true
end

---@param target? integer
---@return boolean deleted
local function workspace_safe_delete(target)
  target = target or vim.api.nvim_get_current_buf()
  local pins = require("plugins.bufferline.pins")
  local was_pinned = pins.is_pinned(target)
  local created = {}
  local replacements = {}

  -- Snacks.bufdelete chooses from every listed buffer in the process. Prime
  -- each affected window's alternate buffer with one owned by that window's
  -- workspace so its global fallback cannot leak another tab's buffer.
  for _, win in ipairs(vim.fn.win_findbuf(target)) do
    local tabpage = vim.api.nvim_win_get_tabpage(win)
    local replacement = replacements[tabpage]
    if not replacement then
      local was_created
      replacement, was_created = replacement_for(tabpage, target)
      replacements[tabpage] = replacement
      if was_created then created[#created + 1] = replacement end
    end
    vim.api.nvim_win_set_buf(win, replacement)
    vim.api.nvim_win_set_buf(win, target)
  end

  if was_pinned then
    local unpinned, pin_error = pins.set(target, false)
    if not unpinned then error(pin_error) end
  end
  local ok, err = pcall(Snacks.bufdelete, { buf = target })
  local deleted = not vim.api.nvim_buf_is_valid(target) or not vim.bo[target].buflisted
  if not deleted then
    if was_pinned then pins.set(target, true) end
    -- The user cancelled the modified-buffer prompt. Remove any placeholder
    -- that was created solely for this attempted deletion.
    for _, bufnr in ipairs(created) do
      if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_delete, bufnr, { force = true }) end
    end
  end
  if not ok then error(err) end
  if deleted then forget_buffer(target) end
  return deleted
end

local function workspace_safe_close_others()
  local current = vim.api.nvim_get_current_buf()
  local pins = require("plugins.bufferline.pins")
  local tabs = require("core.workspace_tabs")
  local candidates = {}

  -- Bufferline's native CloseOthers applies its default `bdelete!` command to
  -- every displayed buffer, including pinned and modified buffers. Build the
  -- workspace-local candidate set explicitly so pins protect buffers from bulk
  -- cleanup and unsaved changes are never discarded.
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if
      bufnr ~= current
      and normal_buffer(bufnr)
      and tabs.buffer_belongs(bufnr)
      and not pins.is_pinned(bufnr)
      and not vim.bo[bufnr].modified
    then
      candidates[#candidates + 1] = bufnr
    end
  end

  for _, bufnr in ipairs(candidates) do
    workspace_safe_delete(bufnr)
  end
end

local function route_kulala_result(callback)
  if vim.bo.filetype ~= "kulala_result" then return false end
  local win = require("plugins.kulala.results").ensure_editor_window()
  if win then
    callback()
  else
    require("core.notify").notify("kulala_result_locked", nil, {
      title = "Kulala Results",
      timeout = 1500,
    })
  end
  return true
end

local function use_unfixed_window(callback)
  if not vim.wo.winfixbuf then
    callback()
    return
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if
      vim.api.nvim_win_is_valid(win)
      and not vim.wo[win].winfixbuf
      and vim.api.nvim_win_get_config(win).relative == ""
    then
      vim.api.nvim_set_current_win(win)
      callback()
      return
    end
  end

  local current_win = vim.api.nvim_get_current_win()
  vim.wo[current_win].winfixbuf = false
  local ok, err = pcall(callback)
  if vim.api.nvim_win_is_valid(current_win) then vim.wo[current_win].winfixbuf = true end
  if not ok then error(err) end
end

---@param bufnr integer
function M.switch(bufnr)
  if not allowed(bufnr) then return end
  if route_kulala_result(function() vim.cmd("buffer " .. bufnr) end) then return end
  use_unfixed_window(function() vim.cmd("buffer " .. bufnr) end)
end

---@param command string
function M.cycle(command)
  if
    route_kulala_result(function()
      -- A newly created editor already contains the source buffer intended by b#.
      if command ~= "b#" then vim.cmd(command) end
    end)
  then
    return
  end
  use_unfixed_window(function()
    if command == "b#" then
      local state = current_history()
      local target = state and state.previous
      if allowed(target) then vim.cmd("buffer " .. target) end
      return
    end
    vim.cmd(command)
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("BufferlineWorkspaceHistory", { clear = true })
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
      seed_window(win)
    end
  end
  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      -- WinNew does not expose the new window id. Seed every unknown window;
      -- existing entries are left untouched, so a split never inherits the
      -- source window's previous-buffer history.
      for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
          seed_window(win)
        end
      end
    end,
    desc = "Start each split with independent alternate-buffer history",
  })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(args)
      local win = vim.api.nvim_get_current_win()
      if not history_allowed(args.buf, win) then return end
      local state = current_history()
      if state.current ~= args.buf then
        state.previous, state.current = state.current, args.buf
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(args) forget_buffer(args.buf) end,
    desc = "Remove deleted buffers from workspace alternate-buffer history",
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args) history[tonumber(args.match)] = nil end,
    desc = "Remove closed split alternate-buffer history",
  })
end

function M.delete()
  if route_kulala_result(workspace_safe_delete) then return end

  local current_win = vim.api.nvim_get_current_win()
  if not vim.wo[current_win].winfixbuf then
    workspace_safe_delete()
    return
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if
      win ~= current_win
      and vim.api.nvim_win_is_valid(win)
      and not vim.wo[win].winfixbuf
      and vim.api.nvim_win_get_config(win).relative == ""
    then
      vim.api.nvim_set_current_win(win)
      workspace_safe_delete()
      return
    end
  end

  -- No normal editor window exists. Temporarily release the lock so Snacks
  -- can choose its replacement buffer without triggering E1513.
  local target_buf = vim.api.nvim_win_get_buf(current_win)
  vim.wo[current_win].winfixbuf = false
  local ok, err = pcall(workspace_safe_delete)
  if vim.api.nvim_win_is_valid(current_win) and vim.api.nvim_win_get_buf(current_win) == target_buf then
    vim.wo[current_win].winfixbuf = true
  end
  if not ok then error(err) end
end

function M.close_others()
  if route_kulala_result(workspace_safe_close_others) then return end
  use_unfixed_window(workspace_safe_close_others)
end

return M
