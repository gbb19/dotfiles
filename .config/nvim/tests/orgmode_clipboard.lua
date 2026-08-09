local failures = {}
local assertions = 0

-- Keep clipboard assertions deterministic in headless environments.
vim.g.clipboard = {
  name = "orgmode-clipboard-test",
  copy = {
    ["+"] = function() end,
    ["*"] = function() end,
  },
  paste = {
    ["+"] = function() return {} end,
    ["*"] = function() return {} end,
  },
}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local root = require("core.workspace_tabs").root() or vim.fn.getcwd()
local path = vim.fs.joinpath(vim.fn.getcwd(), ".orgmode-clipboard-test.org")
local source = {
  "#+title: Clipboard test",
  "",
  "* Parent",
  "Parent body",
  "",
  "** Child",
  "Child body",
  "",
  "* Sibling",
  "Sibling body",
}

vim.fn.writefile(source, path)
local bufnr = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(bufnr, path)
vim.b[bufnr].workspace_security_root = root
vim.api.nvim_set_current_buf(bufnr)
vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, source)
vim.bo[bufnr].filetype = "org"
vim.api.nvim_exec_autocmds("FileType", { buffer = bufnr })

local clipboard = require("plugins.orgmode.clipboard")
local loader = require("plugins.orgmode.loader")
local orgmode, load_error = loader.ensure_loaded(bufnr)
check(orgmode ~= nil, "Orgmode should load for clipboard test: " .. tostring(load_error))

local org_config = require("orgmode.config")
check(
  org_config.org_custom_exports.c ~= nil,
  "Orgmode should expose the clipboard custom export"
)

local function has_clipboard_map()
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
    if map.lhs == " oy" and map.desc == "Org Export to Clipboard" then return true end
  end
  return false
end

check(has_clipboard_map(), "Org buffers should expose the clipboard mapping")
local visual_maps = vim.api.nvim_buf_get_keymap(bufnr, "x")
check(
  vim.iter(visual_maps):any(function(map)
    return map.lhs == " oy" and map.desc == "Org Export to Clipboard"
  end),
  "Org buffers should expose the visual clipboard mapping"
)

vim.fn.setreg('"', "native-export-sentinel")
vim.cmd("OrgCopyExport file")
check(
  vim.wait(5000, function() return vim.fn.getreg('"') ~= "native-export-sentinel" end),
  "the direct clipboard command should use the native process exporter"
)

local function run_export(scope)
  clipboard._set_pending_scope({ bufnr = bufnr, kind = scope })
  local before = scope .. "-export-sentinel"
  vim.fn.setreg('"', before)
  org_config.org_custom_exports.c.action(require("orgmode.export")._exporter)
  check(vim.wait(5000, function() return vim.fn.getreg('"') ~= before end), scope .. " export should finish")
  return vim.fn.getreg('"')
end

local file_export = run_export("file")
check(file_export:find("Parent body", 1, true) ~= nil, "whole-file export should include parent")
check(file_export:find("Sibling", 1, true) ~= nil, "whole-file export should include sibling")

vim.fn.cursor(4, 1)
local heading_export = run_export("heading")
check(heading_export:find("Parent body", 1, true) ~= nil, "heading export should include heading body")
check(heading_export:find("Child body", 1, true) == nil, "heading export should exclude child subtree")

local subtree_export = run_export("subtree")
check(subtree_export:find("Parent body", 1, true) ~= nil, "subtree export should include parent body")
check(subtree_export:find("Child body", 1, true) ~= nil, "subtree export should include child subtree")
check(subtree_export:find("Sibling", 1, true) == nil, "subtree export should exclude sibling")

-- Selection scopes are supplied as lines by the visual mapping. Verify the
-- same path used by the mapping without needing to drive a UI menu in CI.
local selection_export
clipboard._set_pending_scope({
  bufnr = bufnr,
  kind = "selection",
  lines = { "* Selected", "Selected body" },
})
local selection_before = "selection-export-sentinel"
vim.fn.setreg('"', selection_before)
org_config.org_custom_exports.c.action(require("orgmode.export")._exporter)
check(vim.wait(5000, function() return vim.fn.getreg('"') ~= selection_before end), "selection export should finish")
selection_export = vim.fn.getreg('"')
check(selection_export:find("Selected", 1, true) ~= nil, "selection export should include selected lines")
check(selection_export:find("Parent body", 1, true) == nil, "selection export should exclude unselected lines")

vim.api.nvim_buf_delete(bufnr, { force = true })
vim.fn.delete(path)

if #failures > 0 then
  io.stderr:write("Orgmode clipboard test failed:\n- " .. table.concat(failures, "\n- ") .. "\n")
  vim.cmd("cquit 1")
end

print(("Orgmode clipboard test passed: %d assertions"):format(assertions))
