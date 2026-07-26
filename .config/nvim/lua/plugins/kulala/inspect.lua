-- Non-focusable lifecycle wrapper for Kulala's resolved-request inspection.

local M = {}
local upstream = require("plugins.kulala.upstream")
local TIMEOUT_MS = 15000
local closing = {}

local function close(bufnr)
  if closing[bufnr] then return end
  closing[bufnr] = true
  upstream.close_inspection(bufnr)
  closing[bufnr] = nil
end

local function dimensions(lines)
  local width = 1
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  return math.max(1, math.min(width, vim.o.columns - 4)),
    math.max(1, math.min(#lines, vim.o.lines - 4))
end

function M.toggle()
  local existing = upstream.inspection_buffer()
  if existing then
    close(existing)
    return
  end

  local source_buf = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local lines, error = upstream.inspect_request_lines(source_buf)
  if type(lines) ~= "table" or vim.tbl_isempty(lines) then
    require("core.notify").notify("kulala_inspect_failed", error)
    return
  end

  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, "kulala://inspect")
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].filetype = "http"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].modifiable = false

  local width, height = dimensions(lines)
  local win = vim.api.nvim_open_win(bufnr, false, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    focusable = false,
    zindex = 60,
  })
  vim.wo[win].wrap = false

  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter", "BufLeave", "WinLeave" }, {
    buffer = source_buf,
    once = true,
    callback = function() close(bufnr) end,
  })
  vim.defer_fn(function() close(bufnr) end, TIMEOUT_MS)

  -- Opening an inspection must never move focus away from its source window.
  if vim.api.nvim_win_is_valid(source_win) and vim.api.nvim_get_current_win() ~= source_win then
    vim.api.nvim_set_current_win(source_win)
  end
end

M._test = {
  close = close,
  dimensions = dimensions,
  timeout = TIMEOUT_MS,
}

return M
