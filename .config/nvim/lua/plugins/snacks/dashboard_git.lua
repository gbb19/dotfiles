local M = {}

local state = {
  cwd = nil,
  branch = nil,
  loading = false,
  resolved = false,
  generation = 0,
}

---@param stdout string|nil
---@return string|nil
function M.parse_branch(stdout)
  local branch = vim.trim(stdout or "")
  return branch ~= "" and branch or nil
end

local function update_dashboard()
  local ok, snacks = pcall(require, "snacks")
  if ok and snacks.dashboard and type(snacks.dashboard.update) == "function" then pcall(snacks.dashboard.update) end
end

local function dashboard_visible()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].filetype == "snacks_dashboard" then return true end
  end
  return false
end

---@param cwd? string
---@param callback? fun(branch: string|nil)
---@return vim.SystemObj|nil
function M.refresh(cwd, callback)
  if require("core.workspace_security").is_safe() then
    state.generation = state.generation + 1
    state.cwd, state.branch, state.loading, state.resolved = nil, nil, false, true
    if callback then vim.schedule(function() callback(nil) end) end
    return nil
  end

  cwd = vim.fs.normalize(cwd or vim.fn.getcwd())
  if state.loading and state.cwd == cwd then return nil end
  state.generation = state.generation + 1
  local generation = state.generation
  if state.cwd ~= cwd then
    state.cwd, state.branch, state.resolved = cwd, nil, false
  end
  state.loading = true

  local ok, process = pcall(
    vim.system,
    {
      "git",
      "branch",
      "--show-current",
    },
    { cwd = cwd, text = true },
    vim.schedule_wrap(function(result)
      if generation ~= state.generation then return end
      local branch = result.code == 0 and M.parse_branch(result.stdout) or nil
      local changed = not state.resolved or branch ~= state.branch
      state.branch, state.loading, state.resolved = branch, false, true
      if callback then callback(branch) end
      if changed then update_dashboard() end
    end)
  )
  if not ok then
    state.loading, state.resolved, state.branch = false, true, nil
    if callback then vim.schedule(function() callback(nil) end) end
    return nil
  end
  return process
end

function M.refresh_if_visible()
  if dashboard_visible() then M.refresh() end
end

---@return snacks.dashboard.Item|nil
function M.section()
  if require("core.workspace_security").is_safe() then return nil end
  local cwd = vim.fs.normalize(vim.fn.getcwd())
  if state.cwd ~= cwd then
    state.generation = state.generation + 1
    state.cwd, state.branch, state.loading, state.resolved = cwd, nil, false, false
  end
  if not state.resolved and not state.loading then M.refresh(cwd) end
  if not state.branch then return nil end

  return {
    align = "center",
    padding = 1,
    text = {
      { " ", hl = "SnacksDashboardIcon" },
      { state.branch, hl = "SnacksDashboardDesc" },
    },
  }
end

function M.setup()
  vim.api.nvim_create_autocmd({ "FocusGained", "ShellCmdPost", "DirChanged", "TabEnter" }, {
    group = vim.api.nvim_create_augroup("SnacksDashboardGit", { clear = true }),
    callback = M.refresh_if_visible,
  })
  vim.api.nvim_create_autocmd("User", {
    group = "SnacksDashboardGit",
    pattern = "WorkspaceTabChanged",
    callback = M.refresh_if_visible,
  })
end

return M
