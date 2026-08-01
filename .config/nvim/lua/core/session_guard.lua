-- Keep directory-owned auto-session files free of buffers from other worktrees.

local M = {}

local function mixed()
  return require("core.workspace_tabs").session_is_mixed()
end

function M.notify_blocked(action)
  require("core.notify").notify(
    "worktree_session_mixed",
    (action or "Session action") .. " is unavailable while worktree tabs or buffers are open",
    { title = "Auto Session" }
  )
end

---@param action? string
---@return boolean
function M.require_isolated(action)
  if not mixed() then return true end
  M.notify_blocked(action)
  return false
end

---@return boolean
function M.pre_save()
  return M.require_isolated("Session save")
end

---@return boolean
function M.pre_restore()
  return M.require_isolated("Session restore")
end

return M
