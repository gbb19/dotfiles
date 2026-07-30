local M = {}

local label = ""
local generation = 0

---Format a compact worktree badge from Git rev-parse output.
---@param root string
---@param common_dir string
---@param _branch string
---@return string
function M.format(root, common_dir, _branch)
  root = vim.fs.normalize(root)
  common_dir = vim.fs.normalize(common_dir)
  local primary = vim.fs.dirname(common_dir)
  if root == primary then return "" end
  local name = vim.fs.basename(root)
  local prefix = vim.fs.basename(primary) .. "-"
  if name:sub(1, #prefix) == prefix then
    return name:sub(#prefix + 1)
  end
  return name
end

---Return the branch name for statusline display.
---@param branch string
---@param _max_width? integer
---@return string
function M.compact_branch(branch, _max_width)
  return branch
end

---Return the cached lualine component value.
---@return string
function M.status()
  return label
end

---Resolve worktree state asynchronously and refresh lualine when it changes.
function M.refresh()
  if require("core.workspace_security").is_safe() then
    label = ""
    return
  end
  generation = generation + 1
  local current_generation = generation
  local cwd = vim.fn.getcwd()

  vim.system({
    "git",
    "rev-parse",
    "--show-toplevel",
    "--path-format=absolute",
    "--git-common-dir",
    "--abbrev-ref",
    "HEAD",
  }, { cwd = cwd, text = true }, vim.schedule_wrap(function(result)
    if current_generation ~= generation then return end

    local next_label = ""
    if result.code == 0 then
      local lines = vim.split(vim.trim(result.stdout or ""), "\n", { plain = true })
      if #lines >= 3 then next_label = M.format(lines[1], lines[2], lines[3]) end
    end

    if next_label == label then return end
    label = next_label
    local ok, lualine = pcall(require, "lualine")
    if ok then pcall(lualine.refresh) end
  end))
end

function M.setup()
  M.refresh()
  vim.api.nvim_create_autocmd("DirChanged", {
    group = vim.api.nvim_create_augroup("LualineWorktree", { clear = true }),
    callback = M.refresh,
  })
end

return M
