-- Compatibility for Snacks dashboard augroup ownership.

local M = {}

-- Remove this module once the installed Snacks revision contains the guarded
-- deletion from PR #2917 (fix commit f9969a5 or its merged equivalent).
local function dashboard_source(snacks)
  local open = snacks.dashboard and snacks.dashboard.open
  if type(open) ~= "function" then return nil end

  local info = debug.getinfo(open, "S")
  local source = info and info.source or ""
  if source:sub(1, 1) ~= "@" then return nil end
  return source:sub(2)
end

function M.has_upstream_fix(snacks)
  local source = dashboard_source(snacks)
  if not source then return false end

  local ok, lines = pcall(vim.fn.readfile, source)
  if not ok then return false end
  local contents = table.concat(lines, "\n")
  return contents:find("pcall%s*%(%s*vim%.api%.nvim_del_augroup_by_id", 1) ~= nil
end

function M.install(snacks, opts)
  if not (opts and opts.force) and M.has_upstream_fix(snacks) then return false end
  if not snacks.dashboard or type(snacks.dashboard.open) ~= "function" then return false end
  if snacks.dashboard._workspace_unique_augroup then return false end

  local original_open = snacks.dashboard.open
  local opening = false
  local dashboard_group_id = 0

  snacks.dashboard.open = function(...)
    if opening then return original_open(...) end
    local args = { n = select("#", ...), ... }
    local unpack_args = table.unpack or unpack

    local original_create_augroup = vim.api.nvim_create_augroup
    vim.api.nvim_create_augroup = function(name, opts)
      if name == "snacks_dashboard" then
        dashboard_group_id = dashboard_group_id + 1
        name = ("snacks_dashboard_%d"):format(dashboard_group_id)
      end
      return original_create_augroup(name, opts)
    end

    opening = true
    local ok, result = xpcall(function() return original_open(unpack_args(args, 1, args.n)) end, debug.traceback)
    opening = false
    vim.api.nvim_create_augroup = original_create_augroup

    if not ok then error(result, 0) end
    return result
  end
  snacks.dashboard._workspace_unique_augroup = true
  return true
end

return M
