-- Central idempotent Orgmode loader.

local M = {}
local loading = false
local loaded

---@param bufnr? integer
---@return table|nil, string|nil
function M.ensure_loaded(bufnr)
  if loaded then return loaded, nil end
  if loading then return nil, "Orgmode is already loading" end

  local security = require("core.workspace_security")
  if not security.require_trusted("Orgmode") then return nil, "workspace is not trusted" end
  if bufnr and not security.is_buffer_allowed(bufnr) then
    return nil, "buffer is outside the active workspace"
  end

  loading = true
  local ok, orgmode, err = pcall(function()
    local integration = require("plugins.orgmode")
    return integration.setup()
  end)
  loading = false

  if not ok then
    return nil, tostring(orgmode)
  end
  if not orgmode then
    return nil, tostring(err or "Orgmode setup failed")
  end

  loaded = orgmode
  return loaded, nil
end

---@return table|nil
function M.loaded()
  return loaded
end

return M
