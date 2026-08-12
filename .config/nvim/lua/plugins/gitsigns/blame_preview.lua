-- Keep the full line-blame popup readable without changing hunk previews.

local M = {}
local installed = false
local MAX_WIDTH = 80

---@param winid integer
---@param max_width? integer
---@return boolean constrained
local function constrain(winid, max_width)
  if not vim.api.nvim_win_is_valid(winid) then return false end
  if vim.w[winid].gitsigns_preview ~= "blame" then return false end

  local available_width = math.max(1, vim.o.columns - 4)
  local width_limit = math.min(max_width or MAX_WIDTH, available_width)
  local width = vim.api.nvim_win_get_width(winid)
  if width > width_limit then vim.api.nvim_win_set_width(winid, width_limit) end

  vim.wo[winid].wrap = true
  vim.wo[winid].linebreak = true
  vim.wo[winid].breakindent = true
  return true
end

local function constrain_open_blame()
  vim.schedule(function()
    for _, winid in ipairs(vim.api.nvim_list_wins()) do
      constrain(winid)
    end
  end)
end

---@return boolean installed_now
function M.install()
  if installed then return true end

  local group = vim.api.nvim_create_augroup("GitsignsBlamePreview", { clear = true })
  vim.api.nvim_create_autocmd({ "WinNew", "WinScrolled", "VimResized" }, {
    group = group,
    callback = constrain_open_blame,
    desc = "Constrain and wrap the Gitsigns line-blame popup",
  })

  installed = true
  return true
end

M._test = {
  constrain = constrain,
}

return M
