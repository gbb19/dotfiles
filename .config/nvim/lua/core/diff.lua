local M = {}

M.algorithm = "histogram"
M.linematch = 60

function M.setup()
  -- Keep native diff windows (including Diffview) and vim.diff consumers on
  -- the same alignment rules. Remove inherited values before adding ours so
  -- the effective option never depends on list order.
  for _, value in ipairs(vim.opt.diffopt:get()) do
    if value:match("^algorithm:") or value:match("^linematch:") then
      vim.opt.diffopt:remove(value)
    end
  end
  vim.opt.diffopt:append({
    "algorithm:" .. M.algorithm,
    "linematch:" .. M.linematch,
    "indent-heuristic",
  })
end

function M.indices_options()
  return {
    result_type = "indices",
    algorithm = M.algorithm,
    linematch = M.linematch,
    indent_heuristic = true,
  }
end

return M
