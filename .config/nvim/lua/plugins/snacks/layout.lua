local M = {}

---Choose the shared full picker layout for the current editor width.
---@return string
function M.wide_preset()
  return vim.o.columns >= 120 and "wide_default" or "wide_vertical"
end

---Return a fresh layout config so source-specific merges cannot mutate it.
---@return table
function M.wide()
  return {
    cycle = true,
    preset = M.wide_preset,
  }
end

return M
