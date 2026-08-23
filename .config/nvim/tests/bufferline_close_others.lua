require("plugins.bufferline")
local pins = require("plugins.bufferline.pins")
local tabs = require("core.workspace_tabs")

local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function listed(bufnr) return vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted end

local function normal_keymap(lhs)
  for _, mapping in ipairs(vim.api.nvim_get_keymap("n")) do
    if mapping.lhs == lhs then return mapping end
  end
end

local root = tabs.root()
local current = vim.api.nvim_get_current_buf()
local created = {}

local function buffer(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_create_buf(true, false)
  created[#created + 1] = bufnr
  vim.b[bufnr].workspace_security_root = opts.root or root
  if opts.filetype then vim.bo[bufnr].filetype = opts.filetype end
  if opts.modified then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "unsaved" })
    vim.bo[bufnr].modified = true
  end
  return bufnr
end

local pinned = buffer()
local modified = buffer({ modified = true })
local plain_a = buffer()
local plain_b = buffer()
local foreign = buffer({ root = root .. "-other" })
local result = buffer({ filetype = "database_result" })

local ok, err = xpcall(function()
  local close_others = normal_keymap(" bo")
  check(close_others and type(close_others.callback) == "function", "close others should use a guarded Lua callback")
  check(
    close_others and close_others.desc == "Close Other Unpinned Buffers",
    "close others should describe its pin-preserving behavior"
  )
  check(pins.set(pinned, true), "the pinned fixture should be pinnable")
  close_others.callback()

  check(vim.api.nvim_get_current_buf() == current, "close others should preserve the current buffer")
  check(listed(pinned), "close others should preserve pinned buffers")
  check(pins.is_pinned(pinned), "close others should preserve pin state")
  check(listed(modified) and vim.bo[modified].modified, "close others should preserve modified buffers")
  check(not listed(plain_a) and not listed(plain_b), "close others should delete ordinary unpinned buffers")
  check(listed(foreign), "close others should not delete buffers from another workspace")
  check(listed(result), "close others should not delete plugin-owned result buffers")
end, debug.traceback)

if vim.api.nvim_buf_is_valid(current) then vim.api.nvim_set_current_buf(current) end
for _, bufnr in ipairs(created) do
  if vim.api.nvim_buf_is_valid(bufnr) then
    if pins.is_pinned(bufnr) then pcall(pins.set, bufnr, false) end
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
  end
end

if not ok then error(err) end

print(("Bufferline close-others test passed: %d assertions"):format(assertions))
