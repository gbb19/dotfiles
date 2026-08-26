-- Workspace-only tab indicators for Bufferline's public custom-area API.

local M = {}

local function tab_name(tabs, tabpage)
  local ok, name = pcall(vim.api.nvim_tabpage_get_var, tabpage, "name")
  local modified = ok and type(name) == "string" and name:sub(-2) == " *"
  local label = tabs.label(tabpage) or tostring(vim.api.nvim_tabpage_get_number(tabpage))
  local has_diff = #tabs.transient_children(tabpage) > 0
  return label .. (has_diff and " [diff]" or "") .. (modified and " *" or "")
end

---@return { text: string, link: string }[]
function M.render()
  local tabs = require("core.workspace_tabs")
  local tabpages = tabs.workspace_tabpages()
  if #tabpages <= 1 then return {} end

  local current = tabs.effective_workspace_tab()
  local result = {}
  for _, tabpage in ipairs(tabpages) do
    local selected = tabpage == current
    local focused_tab = type(tabs.focused_tab) == "function" and tabs.focused_tab(tabpage) or tabpage
    local tabnr = vim.api.nvim_tabpage_get_number(focused_tab)
    local tab_highlight = selected and "BufferLineTabSelected" or "BufferLineTab"
    local separator_highlight = selected and "BufferLineTabSeparatorSelected" or "BufferLineTabSeparator"
    result[#result + 1] = { text = "▏", link = separator_highlight }
    result[#result + 1] = {
      text = ("%%%dT %s %%T"):format(tabnr, tab_name(tabs, tabpage)),
      link = tab_highlight,
    }
    result[#result + 1] = { text = "▕", link = separator_highlight }
  end
  return result
end

return M
