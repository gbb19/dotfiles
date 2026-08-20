local M = {}

local states = {}

local function current_state(cwd)
  cwd = vim.fs.normalize(cwd or vim.fn.getcwd())
  states[cwd] = states[cwd] or { label = "", branch = "", generation = 0 }
  return states[cwd], cwd
end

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
  if name:sub(1, #prefix) == prefix then return name:sub(#prefix + 1) end
  return name
end

---Return the branch name for statusline display.
---@param branch string
---@param _max_width? integer
---@return string
function M.compact_branch(branch, _max_width) return branch end

---Return the cached lualine component value.
---@return string
function M.status() return current_state().label end

---Return the cached branch for the active tab-local cwd.
---@return string
function M.branch() return current_state().branch end

---Resolve worktree state asynchronously and refresh lualine when it changes.
function M.refresh()
  if require("core.workspace_security").is_safe() then
    local state = current_state()
    state.label, state.branch = "", ""
    return
  end
  local state, cwd = current_state()
  state.generation = state.generation + 1
  local current_generation = state.generation

  vim.system(
    {
      "git",
      "rev-parse",
      "--show-toplevel",
      "--path-format=absolute",
      "--git-common-dir",
      "--abbrev-ref",
      "HEAD",
    },
    { cwd = cwd, text = true },
    vim.schedule_wrap(function(result)
      if current_generation ~= state.generation then return end

      local next_label, next_branch = "", ""
      if result.code == 0 then
        local lines = vim.split(vim.trim(result.stdout or ""), "\n", { plain = true })
        if #lines >= 3 then
          next_label = M.format(lines[1], lines[2], lines[3])
          next_branch = lines[3]
        end
      end

      local function apply(branch)
        if current_generation ~= state.generation then return end
        if next_label == state.label and branch == state.branch then return end
        state.label, state.branch = next_label, branch
        local ok, lualine = pcall(require, "lualine")
        if ok then pcall(lualine.refresh) end
      end

      if next_branch ~= "HEAD" then
        apply(next_branch)
        return
      end

      -- Match lualine's detached-HEAD behavior without relying on its global,
      -- buffer-keyed branch cache.
      vim.system(
        { "git", "rev-parse", "--short", "HEAD" },
        { cwd = cwd, text = true },
        vim.schedule_wrap(function(head) apply(head.code == 0 and vim.trim(head.stdout or "") or "HEAD") end)
      )
    end)
  )
end

function M.setup()
  M.refresh()
  vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained", "ShellCmdPost", "TabEnter", "TermClose" }, {
    group = vim.api.nvim_create_augroup("LualineWorktree", { clear = true }),
    callback = M.refresh,
  })
  vim.api.nvim_create_autocmd("User", {
    group = "LualineWorktree",
    pattern = "WorkspaceTabChanged",
    callback = M.refresh,
  })
end

return M
