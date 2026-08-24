local M = {}

local function current_view_file()
  local ok, lib = pcall(require, "diffview.lib")
  local view = ok and lib.get_current_view() or nil
  if not view or type(view.infer_cur_file) ~= "function" then return nil end

  local file = view:infer_cur_file()
  if not file or type(file.absolute_path) ~= "string" or file.absolute_path == "" then return nil end
  if vim.fn.filereadable(file.absolute_path) ~= 1 then
    error(("File does not exist on disk: '%s'"):format(file.absolute_path), 0)
  end

  local cursor
  if file == view.cur_entry and view.cur_layout and type(view.cur_layout.get_main_win) == "function" then
    local win = view.cur_layout:get_main_win()
    if win and win.id and vim.api.nvim_win_is_valid(win.id) then cursor = vim.api.nvim_win_get_cursor(win.id) end
  end
  return view, file, cursor
end

---Open the selected Diffview file in the workspace that owns the view.
---Diffview's upstream action targets the previous non-view tab globally, which
---can be a different worktree when several workspace tabs have child views.
---@return boolean
function M.goto_file_edit()
  local view, file, cursor = current_view_file()
  if not view then return false end

  local tabs = require("core.workspace_tabs")
  local parent = tabs.parent(view.tabpage)
  if not parent or not vim.api.nvim_tabpage_is_valid(parent) then
    require("diffview.actions").goto_file_edit()
    return true
  end

  vim.api.nvim_set_current_tabpage(parent)
  if file.layout and type(file.layout.restore_winopts) == "function" then file.layout:restore_winopts() end
  vim.cmd.edit(vim.fn.fnameescape(file.absolute_path))
  if cursor then require("diffview.utils").set_cursor(0, unpack(cursor)) end
  return true
end

return M
