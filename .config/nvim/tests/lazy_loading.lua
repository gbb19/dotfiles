local lazy_filetype = require("core.lazy_filetype")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local group = "LazyFileTypeTest"
vim.api.nvim_create_augroup(group, { clear = true })
local allowed = false
local loads = 0
local state = lazy_filetype.setup({
  group = group,
  pattern = "sql",
  allowed = function() return allowed end,
  load = function() loads = loads + 1 end,
})

local blocked = vim.api.nvim_create_buf(true, false)
vim.bo[blocked].filetype = "sql"
vim.api.nvim_exec_autocmds("FileType", { buffer = blocked })
check(loads == 0, "a rejected buffer must not load the FileType plugin")
check(not state.is_loaded(), "a rejected buffer must not consume the loader")

allowed = true
vim.api.nvim_exec_autocmds("FileType", { buffer = blocked })
check(loads == 1, "the first allowed buffer must load the FileType plugin")
check(state.is_loaded(), "successful loading must mark the loader as loaded")

vim.api.nvim_exec_autocmds("FileType", { buffer = blocked })
check(loads == 1, "a successful FileType loader must run only once")
check(#vim.api.nvim_get_autocmds({ group = group, event = "FileType" }) == 0, "successful loading must remove its autocmd")

if vim.api.nvim_buf_is_valid(blocked) then vim.api.nvim_buf_delete(blocked, { force = true }) end
vim.api.nvim_del_augroup_by_name(group)

print(("Lazy loading regression test passed: %d assertions"):format(assertions))
