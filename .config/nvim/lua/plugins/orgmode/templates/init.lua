local M = {}

local template_files = {
  j = "daily",
  n = "note",
  t = "task",
}

---@param context table
---@return table
function M.load(context)
  local templates = {}

  for key, name in pairs(template_files) do
    local template = require("plugins.orgmode.templates." .. name)
    templates[key] = type(template) == "function" and template(context) or template
  end

  return templates
end

return M
