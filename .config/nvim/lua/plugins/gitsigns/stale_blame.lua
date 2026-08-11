-- Keep current-line blame quiet while a checkout or workspace attach replaces
-- the current file set.
--
-- Gitsigns' repo watcher can briefly leave an attached Git object without a
-- relative path when the current file does not exist on the new branch. The
-- blame updater already treats other stale contexts as "no blame"; extend that
-- boundary to this transient state without swallowing unrelated errors.

local M = {}
local installed = false

local function pack(...)
  return { n = select("#", ...), ... }
end

local function missing_relpath(entry)
  return entry and entry.git_obj and entry.git_obj.relpath == nil
end

local function invalid_buffer(entry)
  return entry
    and type(entry.bufnr) == "number"
    and not vim.api.nvim_buf_is_valid(entry.bufnr)
end

---@param original function
---@return function
local function guard(original)
  return function(entry, ...)
    if missing_relpath(entry) or invalid_buffer(entry) then return nil end

    local result = pack(pcall(original, entry, ...))
    if result[1] then
      if invalid_buffer(entry) then return nil end
      return unpack(result, 2, result.n)
    end

    -- Workspace attach can wipe the source buffer while Gitsigns' debounced
    -- blame coroutine is between validity checks. Any result from that stale
    -- cache entry is unusable, including errors raised by vim.bo[bufnr].
    if invalid_buffer(entry) then return nil end
    if missing_relpath(entry) and tostring(result[2]):find("assertion failed", 1, true) then
      return nil
    end
    error(result[2], 0)
  end
end

---@return boolean installed_now
function M.install()
  if installed then return true end

  local ok, cache = pcall(require, "gitsigns.cache")
  local entry = ok and cache.CacheEntry
  if not entry or type(entry.get_blame) ~= "function" then return false end

  entry.get_blame = guard(entry.get_blame)
  installed = true
  return true
end

return M
