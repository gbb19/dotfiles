local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local ok, error_message = pcall(require, "plugins.lsp")
if not ok then
  io.stderr:write("Codebook LSP configuration failed to load: " .. tostring(error_message) .. "\n")
  vim.cmd("cquit 1")
end

local languages = require("languages")
check(vim.tbl_contains(languages.lsp_servers, "codebook"), "Codebook must be registered as an LSP server")
check(vim.lsp.config.codebook ~= nil, "Codebook LSP config must be available")

local config = vim.lsp.config.codebook
for _, filetype in ipairs({ "lua", "go", "javascript", "typescript", "typescriptreact", "markdown", "text", "org" }) do
  check(vim.tbl_contains(config.filetypes or {}, filetype), "Codebook filetypes must include " .. filetype)
end
for _, filetype in ipairs({ "kulala_result", "database_result", "database_explain", "http", "rest" }) do
  check(not vim.tbl_contains(config.filetypes or {}, filetype), "Codebook must exclude transient filetype " .. filetype)
end

local source_buf = vim.api.nvim_create_buf(false, false)
local source_path = vim.fs.joinpath(vim.fn.getcwd(), "codebook_fixture.lua")
vim.api.nvim_buf_set_name(source_buf, source_path)
vim.bo[source_buf].filetype = "lua"

local root_called = false
config.root_dir(source_buf, function() root_called = true end)
check(root_called == true, "Codebook must attach to a real source file in the project root")

local scratch_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(scratch_buf, "kulala-result://fixture/001")
vim.bo[scratch_buf].filetype = "markdown"
local scratch_root_called = false
config.root_dir(scratch_buf, function() scratch_root_called = true end)
check(scratch_root_called == false, "Codebook must reject virtual/scratch result buffers")

local org_root = vim.fn.tempname()
vim.fn.mkdir(org_root, "p")
vim.env.ORG_DIRECTORY = org_root
local org_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(org_buf, vim.fs.joinpath(org_root, "inbox.org"))
vim.bo[org_buf].filetype = "org"
local detected_org_root
config.root_dir(org_buf, function(root) detected_org_root = root end)
check(
  detected_org_root == vim.uv.fs_realpath(org_root),
  "Codebook must use ORG_DIRECTORY as the Org buffer root"
)

vim.api.nvim_buf_delete(source_buf, { force = true })
vim.api.nvim_buf_delete(scratch_buf, { force = true })
vim.api.nvim_buf_delete(org_buf, { force = true })

if #failures > 0 then
  io.stderr:write(("Codebook configuration failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Codebook configuration passed: %d assertions"):format(assertions))
