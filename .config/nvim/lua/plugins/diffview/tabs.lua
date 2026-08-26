local M = {}

local last_used_sequence = 0
local action_slot_var = "dotfiles_diffview_action_slot"
local last_used_var = "dotfiles_diffview_last_used"

local function get_var(tabpage, name)
  local ok, value = pcall(vim.api.nvim_tabpage_get_var, tabpage, name)
  return ok and value or nil
end

---@param tabpage integer
---@return boolean
function M.is_diffview(tabpage)
  local tabs = require("core.workspace_tabs")
  if not tabs.is_transient(tabpage) or tabs.kind(tabpage) ~= "diffview" then return false end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype:match("^Diffview") then return true end
  end
  return false
end

---@param tabpage integer
---@return string|nil
function M.slot(tabpage)
  local value = get_var(tabpage, action_slot_var)
  return type(value) == "string" and value ~= "" and value or nil
end

---@param tabpage integer
---@param slot string
function M.set_slot(tabpage, slot)
  vim.api.nvim_tabpage_set_var(tabpage, action_slot_var, slot)
end

---@param tabpage integer
---@return number
function M.last_used(tabpage)
  local value = get_var(tabpage, last_used_var)
  return type(value) == "number" and value or 0
end

---@param tabpage integer
---@return boolean
function M.touch(tabpage)
  if not vim.api.nvim_tabpage_is_valid(tabpage) or not M.is_diffview(tabpage) then return false end
  last_used_sequence = last_used_sequence + 1
  vim.api.nvim_tabpage_set_var(tabpage, last_used_var, last_used_sequence)
  local tabs = require("core.workspace_tabs")
  local parent = tabs.parent(tabpage)
  if parent and type(tabs.set_active_focus) == "function" then
    tabs.set_active_focus(parent, tabpage)
  end
  return true
end

return M
