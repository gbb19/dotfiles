local M = {}

local function is_disabled(value) return value ~= nil and value ~= false end

local function protected_buffer(bufnr)
  return vim.b[bufnr].workspace_security_quarantined == true
    or vim.b[bufnr].workspace_security_git_editor_artifact == true
end

---@param bufnr? integer
---@return {global_enabled: boolean, buffer_enabled: boolean, effective: boolean, reason: string|nil}
function M.state(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return {
      global_enabled = not is_disabled(vim.g.disable_autoformat),
      buffer_enabled = false,
      effective = false,
      reason = "invalid buffer",
    }
  end

  local global_enabled = not is_disabled(vim.g.disable_autoformat)
  local buffer_enabled = not is_disabled(vim.b[bufnr].disable_autoformat)
  local security = require("core.workspace_security")
  local reason

  if security.is_safe() then
    reason = "Workspace Safe Mode"
  elseif protected_buffer(bufnr) then
    reason = "protected workspace buffer"
  elseif not security.is_buffer_allowed(bufnr) then
    reason = "buffer is outside a trusted workspace"
  elseif not global_enabled then
    reason = "global toggle is disabled"
  elseif not buffer_enabled then
    reason = "buffer toggle is disabled"
  end

  return {
    global_enabled = global_enabled,
    buffer_enabled = buffer_enabled,
    effective = reason == nil,
    reason = reason,
  }
end

---@param bufnr? integer
---@return boolean
function M.is_enabled(bufnr) return M.state(bufnr).effective end

local function notify_toggle(scope, bufnr, blocked)
  local state = M.state(bufnr)
  local selected_enabled
  if scope == "global" then
    selected_enabled = state.global_enabled
  else
    selected_enabled = state.buffer_enabled
  end
  local selected_scope = scope == "global" and "globally" or "for this buffer"
  local selected_status = selected_enabled and "enabled" or "disabled"
  local effective_status = state.effective and "ON" or ("OFF (%s)"):format(state.reason)
  local detail

  if blocked then
    detail = ("Format on save cannot be toggled for this protected buffer. Effective state: %s."):format(
      effective_status
    )
  else
    detail = ("Format on save %s %s. Effective state for current buffer: %s."):format(
      selected_status,
      selected_scope,
      effective_status
    )
  end

  require("core.notify").notify(blocked and "format_on_save_toggle_blocked" or "format_on_save_status", detail, {
    title = "Formatting",
  })
end

---@param bufnr? integer
function M.toggle_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  if protected_buffer(bufnr) then
    notify_toggle("buffer", bufnr, true)
    return
  end

  vim.b[bufnr].disable_autoformat = not is_disabled(vim.b[bufnr].disable_autoformat)
  notify_toggle("buffer", bufnr, false)
end

function M.toggle_global()
  vim.g.disable_autoformat = not is_disabled(vim.g.disable_autoformat)
  notify_toggle("global", vim.api.nvim_get_current_buf(), false)
end

function M.setup()
  vim.api.nvim_create_user_command("FormatToggle", function() M.toggle_buffer() end, {
    desc = "Toggle format on save for the current buffer",
  })
  vim.api.nvim_create_user_command("FormatToggleGlobal", M.toggle_global, {
    desc = "Toggle format on save globally",
  })

  vim.keymap.set("n", "<leader>uf", function() M.toggle_buffer() end, {
    desc = "Toggle Format on Save (Buffer)",
  })
  vim.keymap.set("n", "<leader>uF", M.toggle_global, {
    desc = "Toggle Format on Save (Global)",
  })
end

return M
