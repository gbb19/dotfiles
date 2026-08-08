-- Database background process tracking and cancellation by buffer.

local M = {}

---@type table<integer, table<string, table[]>>
local active = {}

---@param bufnr integer
---@param scopes string[]
---@return boolean
function M.has_for_buf(bufnr, scopes)
  local buffer_scopes = active[bufnr]
  if not buffer_scopes then return false end
  for _, scope in ipairs(scopes) do
    if #(buffer_scopes[scope] or {}) > 0 then return true end
  end
  return false
end

---@param bufnr integer
---@param scope string
---@return integer
function M.count(bufnr, scope)
  local buffer_scopes = active[bufnr]
  return buffer_scopes and #(buffer_scopes[scope] or {}) or 0
end

---@param scopes string[]
---@return integer
function M.count_all(scopes)
  local total = 0
  for _, buffer_scopes in pairs(active) do
    for _, scope in ipairs(scopes) do
      total = total + #(buffer_scopes[scope] or {})
    end
  end
  return total
end

--- Track a background job for a buffer.
--- @param bufnr integer
--- @param job table
--- @param scope? string
function M.track(bufnr, job, scope)
  scope = scope or "default"
  active[bufnr] = active[bufnr] or {}
  active[bufnr][scope] = active[bufnr][scope] or {}
  table.insert(active[bufnr][scope], job)
end

--- Stop tracking a completed background job.
--- @param bufnr integer
--- @param job table
--- @param scope? string
function M.untrack(bufnr, job, scope)
  scope = scope or "default"
  local buffer_scopes = active[bufnr]
  local buffer_jobs = buffer_scopes and buffer_scopes[scope]
  if not buffer_jobs then return end
  for index, tracked in ipairs(buffer_jobs) do
    if tracked == job then
      table.remove(buffer_jobs, index)
      break
    end
  end
  if #buffer_jobs == 0 then buffer_scopes[scope] = nil end
  if not next(buffer_scopes) then active[bufnr] = nil end
end

--- Request cancellation for all background jobs tracked for a buffer.
---
--- Tracking intentionally remains in place until the runner's process-exit
--- callback calls `untrack`.  A SIGTERM request is not proof that the child
--- has exited: profile changes must remain blocked while the old process can
--- still write output or invoke a late callback.
--- @param bufnr integer
--- @param scope? string
function M.kill_for_buf(bufnr, scope)
  local buffer_scopes = active[bufnr]
  if not buffer_scopes then return 0 end
  local count = 0

  local function kill_scope(scope_name)
    for _, job in ipairs(buffer_scopes[scope_name] or {}) do
      count = count + 1
      pcall(function() job:kill(9) end)
    end
  end

  if scope then
    kill_scope(scope)
  else
    for scope_name in pairs(buffer_scopes) do
      kill_scope(scope_name)
    end
  end
  return count
end

function M.kill_all()
  for bufnr in pairs(active) do
    M.kill_for_buf(bufnr)
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = M.kill_all,
})

vim.api.nvim_create_autocmd("BufDelete", {
  callback = function(args)
    M.kill_for_buf(args.buf)
  end,
})

return M
