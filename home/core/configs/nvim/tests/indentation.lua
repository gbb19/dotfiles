-- Personal filetype defaults must survive native EditorConfig discovery when
-- no project supplies its own indentation rules.
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end
local original = vim.api.nvim_get_current_buf()
local buffers = {}
local temporary = vim.fn.tempname()
vim.fn.mkdir(temporary, "p")

local function buffer(path, filetype)
  local bufnr = vim.api.nvim_create_buf(false, true)
  buffers[#buffers + 1] = bufnr
  vim.bo[bufnr].buftype = ""
  vim.api.nvim_buf_set_name(bufnr, path)
  vim.api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].filetype = filetype
  -- This runs after ftplugins when opening a file normally.
  require("editorconfig").config(bufnr)
  return bufnr
end

local ok, err = xpcall(function()
  local config = vim.fn.stdpath("config")
  local python = buffer(vim.fs.joinpath(config, ".indent-probe.py"), "python")
  check(vim.bo[python].shiftwidth == 4, "Python indentation should use four spaces")
  check(vim.bo[python].softtabstop == 4, "typing Tab in Python should insert four spaces")
  check(vim.bo[python].tabstop == 4 and vim.bo[python].expandtab, "Python should use spaces with four-column tab stops")
  local lua = buffer(vim.fs.joinpath(config, ".indent-probe.lua"), "lua")
  check(vim.bo[lua].shiftwidth == 2, "Lua should retain its two-space filetype setting")
  local go = buffer(vim.fs.joinpath(config, ".indent-probe.go"), "go")
  check(not vim.bo[go].expandtab, "Go should retain its native-tab filetype setting")

  vim.fn.writefile(
    { "root = true", "[*.py]", "indent_style = space", "indent_size = 6" },
    vim.fs.joinpath(temporary, ".editorconfig")
  )
  local project = buffer(vim.fs.joinpath(temporary, "project.py"), "python")
  check(vim.bo[project].shiftwidth == 6, "an explicit project EditorConfig must still override personal defaults")
end, debug.traceback)

vim.api.nvim_set_current_buf(original)
for _, bufnr in ipairs(buffers) do
  vim.api.nvim_buf_delete(bufnr, { force = true })
end
vim.fn.delete(temporary, "rf")
if not ok then error(err) end
print(("Language indentation tests passed: %d assertions"):format(assertions))
