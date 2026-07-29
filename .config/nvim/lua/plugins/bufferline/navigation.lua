-- Guard Bufferline actions from replacing plugin-owned or winfixbuf windows.

local M = {}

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
  if route_kulala_result(function() vim.cmd("buffer " .. bufnr) end) then return end
  use_unfixed_window(function() vim.cmd("buffer " .. bufnr) end)
end

---@param command string
function M.cycle(command)
  if route_kulala_result(function()
    -- A newly created editor already contains the source buffer intended by b#.
    if command ~= "b#" then vim.cmd(command) end
  end) then return end
  use_unfixed_window(function() vim.cmd(command) end)
end

function M.delete()
  if route_kulala_result(function() Snacks.bufdelete() end) then return end

  local current_win = vim.api.nvim_get_current_win()
  if not vim.wo[current_win].winfixbuf then
    Snacks.bufdelete()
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
      Snacks.bufdelete()
      return
    end
  end

  -- No normal editor window exists. Temporarily release the lock so Snacks
  -- can choose its replacement buffer without triggering E1513.
  local target_buf = vim.api.nvim_win_get_buf(current_win)
  vim.wo[current_win].winfixbuf = false
  local ok, err = pcall(Snacks.bufdelete)
  if vim.api.nvim_win_is_valid(current_win) and vim.api.nvim_win_get_buf(current_win) == target_buf then
    vim.wo[current_win].winfixbuf = true
  end
  if not ok then error(err) end
end

return M
