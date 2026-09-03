-- Small adapter around Bufferline's pinned group so workspace sessions can
-- persist pins by file path instead of unstable buffer IDs.

local M = {}

local function groups(load_plugin)
  if load_plugin and not package.loaded["bufferline"] then pcall(require, "plugins.bufferline") end
  local ok, value = pcall(require, "bufferline.groups")
  if not ok or type(value) ~= "table" then return nil end
  return value
end

local function runtime_is_pinned(bufnr, value)
  return type(value._is_pinned) == "function" and value._is_pinned({ id = bufnr }) == true
end

local function append_to_pinned_group(bufnr)
  -- Re-render once so Bufferline has already split the newly pinned buffer
  -- into its pinned group. Moving it right one slot at a time preserves the
  -- order of every existing pin instead of swapping with the group's tail.
  if type(_G.nvim_bufferline) == "function" then pcall(_G.nvim_bufferline) end
  local ok, bufferline = pcall(require, "bufferline")
  if not ok or type(bufferline.get_elements) ~= "function" or type(bufferline.move_to) ~= "function" then return end

  local elements = bufferline.get_elements().elements or {}
  local from, last_pinned
  for index, element in ipairs(elements) do
    if element.id == bufnr then from = index end
    if M.is_pinned(element.id) then last_pinned = index end
  end
  if not from or not last_pinned or from >= last_pinned then return end
  for index = from, last_pinned - 1 do
    bufferline.move_to(index + 1, index)
  end
end

---@param bufnr number
---@return boolean
function M.is_pinned(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return false end
  local value = groups(false)
  if value and runtime_is_pinned(bufnr, value) then return true end

  -- Bufferline mirrors pins to this path list for native :mksession support.
  -- Keep the fallback for the short interval before its group state is ready.
  local persisted = vim.g.BufferlinePinnedBuffers
  if type(persisted) ~= "string" or persisted == "" then return false end
  local path = vim.api.nvim_buf_get_name(bufnr)
  for _, pinned in ipairs(vim.split(persisted, ",", { plain = true, trimempty = true })) do
    if pinned == path then return true end
  end
  return false
end

---@param bufnr number
---@param pinned boolean
---@return boolean
---@return string|nil
function M.set(bufnr, pinned)
  if not vim.api.nvim_buf_is_valid(bufnr) then return false, "cannot pin an invalid buffer" end
  local value = groups(true)
  if
    not value
    or type(value._is_pinned) ~= "function"
    or type(value.add_element) ~= "function"
    or type(value.remove_element) ~= "function"
  then
    return false, "Bufferline pin support is unavailable"
  end

  if runtime_is_pinned(bufnr, value) ~= pinned then
    local element = { id = bufnr }
    if pinned then
      value.add_element("pinned", element)
    else
      value.remove_element("pinned", element)
    end
  end
  if runtime_is_pinned(bufnr, value) ~= pinned then return false, "could not update the Bufferline pin" end
  return true, nil
end

---@param bufnr? number
---@return boolean
---@return string|nil
function M.toggle(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local pinned = not M.is_pinned(bufnr)
  local ok, err = M.set(bufnr, pinned)
  if not ok then return false, err end
  if pinned then append_to_pinned_group(bufnr) end
  pcall(vim.cmd, "redrawtabline")
  return true, nil
end

---@param bufnr number
---@param opts? table
---@return boolean
---@return any
function M.delete(bufnr, opts)
  if not vim.api.nvim_buf_is_valid(bufnr) then return true, nil end
  local was_pinned = M.is_pinned(bufnr)
  if was_pinned then
    local unpinned, pin_error = M.set(bufnr, false)
    if not unpinned then return false, pin_error end
  end

  local called, result = pcall(vim.api.nvim_buf_delete, bufnr, opts or {})
  local deleted = not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].buflisted
  if not deleted and was_pinned then pcall(M.set, bufnr, true) end
  if not called then return false, result end
  return deleted, result
end

---@param buffers string[] Absolute paths belonging to one workspace.
---@param pinned_paths string[] Absolute paths that should remain pinned.
---@return boolean
---@return string|nil
function M.apply(buffers, pinned_paths)
  local wanted = {}
  for _, path in ipairs(pinned_paths) do
    wanted[path] = true
  end
  for _, path in ipairs(buffers) do
    local bufnr = vim.fn.bufnr(path)
    if bufnr < 0 or not vim.api.nvim_buf_is_valid(bufnr) then
      return false, "could not find restored buffer " .. path
    end
    local ok, err = M.set(bufnr, wanted[path] == true)
    if not ok then return false, err end
  end
  pcall(vim.cmd, "redrawtabline")
  return true, nil
end

return M
