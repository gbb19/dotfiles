local M = {}

local windows = setmetatable({}, { __mode = "k" })

---@class SnacksGitHelpEntry
---@field key string
---@field desc string

---@param owner table
function M.close(owner)
  local state = windows[owner]
  windows[owner] = nil
  if state and state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
end

---@param entries SnacksGitHelpEntry[]
---@return string[] lines
---@return integer key_width
function M.format(entries)
  local key_width = 0
  for _, entry in ipairs(entries) do
    key_width = math.max(key_width, vim.fn.strdisplaywidth(entry.key))
  end

  local lines = {}
  for _, entry in ipairs(entries) do
    local padding = string.rep(" ", key_width - vim.fn.strdisplaywidth(entry.key))
    lines[#lines + 1] = "  " .. entry.key .. padding .. "  " .. entry.desc .. "  "
  end
  return lines, key_width
end

---Toggle a compact contextual keymap overlay for a Git picker.
---@param owner table
---@param title string
---@param entries SnacksGitHelpEntry[]
---@return integer|nil win
function M.toggle(owner, title, entries)
  local existing = windows[owner]
  if existing and existing.win and vim.api.nvim_win_is_valid(existing.win) then
    M.close(owner)
    return nil
  end

  local lines, key_width = M.format(entries)
  local width = vim.fn.strdisplaywidth(title) + 4
  for _, line in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(line)) end
  width = math.min(width, math.max(1, vim.o.columns - 4))
  local height = math.min(#lines, math.max(1, vim.o.lines - 4))
  local row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "snacks_git_help"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " " .. title .. " ",
    title_pos = "center",
    focusable = false,
    zindex = 250,
  })
  vim.wo[win].wrap = false
  vim.wo[win].winhl = "NormalFloat:NormalFloat,FloatBorder:FloatBorder,FloatTitle:Title"

  local namespace = vim.api.nvim_create_namespace("SnacksGitContextHelp")
  for index, entry in ipairs(entries) do
    vim.api.nvim_buf_set_extmark(buf, namespace, index - 1, 2, {
      end_col = 2 + #entry.key,
      hl_group = "Special",
    })
    vim.api.nvim_buf_set_extmark(buf, namespace, index - 1, 2 + #entry.key + (key_width - #entry.key) + 2, {
      end_col = #lines[index] - 2,
      hl_group = "Comment",
    })
  end

  windows[owner] = { win = win, buf = buf }
  return win
end

return M
