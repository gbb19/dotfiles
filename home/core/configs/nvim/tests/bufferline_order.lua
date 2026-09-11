require("plugins.bufferline")
local pins = require("plugins.bufferline.pins")

local failures = {}
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function mapping(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == lhs then return map end
  end
end

local root = require("core.workspace_tabs").root()
local created = {}
for _, name in ipairs({ "pin-order-a.lua", "pin-order-b.lua", "pin-order-c.lua" }) do
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, vim.fs.joinpath(root, name))
  vim.b[bufnr].workspace_security_root = root
  created[#created + 1] = bufnr
end

_G.nvim_bufferline()
vim.api.nvim_set_current_buf(created[3])
check(pins.toggle(created[3]), "the first buffer should be pinnable")
vim.api.nvim_set_current_buf(created[2])
check(pins.toggle(created[2]), "the second buffer should be pinnable")
_G.nvim_bufferline()

local order = require("bufferline").get_elements().elements
local pinned = {}
local positions = {}
for index, element in ipairs(order) do
  positions[element.id] = index
  if pins.is_pinned(element.id) then pinned[#pinned + 1] = element.id end
end
check(
  vim.deep_equal(pinned, { created[3], created[2] }),
  "a newly pinned buffer should be appended after existing pins"
)

local find_buffers = mapping(" fb")
local original_picker = Snacks.picker
local git_repo = require("core.git.repo")
local original_status_async = git_repo.status_async
local picker_options
Snacks.picker = function(options) picker_options = options end
find_buffers.callback()
Snacks.picker = original_picker
check(
  picker_options.cwd == root,
  "the buffer picker should render every path relative to the workspace root"
)
git_repo.status_async = function(_, callback)
  callback({})
  return function() end
end
local async = {
  aborted = function() return false end,
  on = function() end,
  resume = function() end,
  suspend = function() end,
}
local found = picker_options.finder(nil, {
  async = async,
  filter = { filter = function(_, values) return values end },
  picker = { closed = false },
})
git_repo.status_async = original_status_async
local items = {}
if type(found) == "function" then
  found(function(item) items[#items + 1] = item end)
else
  items = found
end
local previous = 0
for _, item in ipairs(items) do
  check(positions[item.buf] and positions[item.buf] > previous, "the picker should follow Bufferline's displayed order")
  check(item.pos[1] >= 1, "an unvisited buffer preview should start at a valid line")
  previous = positions[item.buf] or previous
end

for _, bufnr in ipairs(created) do
  if pins.is_pinned(bufnr) then pins.set(bufnr, false) end
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end

if #failures > 0 then
  error(("bufferline order failed (%d/%d):\n- %s"):format(#failures, assertions, table.concat(failures, "\n- ")))
end
print(("bufferline order passed: %d assertions"):format(assertions))
