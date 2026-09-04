require("plugins.bufferline")

local navigation = require("plugins.bufferline.navigation")
local tabs = require("core.workspace_tabs")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local root = tabs.root()
local original_win = vim.api.nvim_get_current_win()
local original_buf = vim.api.nvim_get_current_buf()
local created = {}

local function buffer(filetype)
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.b[bufnr].workspace_security_root = root
  if filetype then vim.bo[bufnr].filetype = filetype end
  created[#created + 1] = bufnr
  return bufnr
end

local left_a = buffer()
local left_b = buffer()
local right_c = buffer()
local right_d = buffer()
local result = buffer("database_result")
local right_win

local ok, err = xpcall(function()
  vim.api.nvim_set_current_buf(left_a)
  vim.api.nvim_set_current_buf(left_b)

  vim.cmd("vsplit")
  right_win = vim.api.nvim_get_current_win()
  check(right_win ~= original_win, "the fixture should create a separate split")
  check(vim.api.nvim_get_current_buf() == left_b, "a new split should start on the source buffer")

  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == left_b, "a new split must not inherit the source split's previous buffer")

  vim.api.nvim_set_current_buf(right_c)
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == left_b, "the new split should seed history from its initial buffer")
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == right_c, "the new split should toggle back to its own current buffer")

  vim.api.nvim_set_current_win(original_win)
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == left_a, "the source split should retain its own previous buffer")
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == left_b, "the source split should toggle independently")

  vim.api.nvim_set_current_win(right_win)
  check(vim.api.nvim_get_current_buf() == right_c, "switching windows must not change either split's history")
  vim.api.nvim_set_current_buf(right_d)
  vim.api.nvim_buf_delete(right_c, { force = true })
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == right_d, "a deleted previous buffer should make the toggle a no-op")

  vim.api.nvim_set_current_buf(result)
  vim.api.nvim_set_current_buf(left_b)
  navigation.cycle("b#")
  check(vim.api.nvim_get_current_buf() == right_d, "plugin result buffers should stay out of split history")
end, debug.traceback)

if right_win and vim.api.nvim_win_is_valid(right_win) then vim.api.nvim_win_close(right_win, true) end
if vim.api.nvim_win_is_valid(original_win) then
  vim.api.nvim_set_current_win(original_win)
  if vim.api.nvim_buf_is_valid(original_buf) then vim.api.nvim_set_current_buf(original_buf) end
end
for _, bufnr in ipairs(created) do
  if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_delete, bufnr, { force = true }) end
end

if not ok then error(err) end

print(("Bufferline split navigation test passed: %d assertions"):format(assertions))
