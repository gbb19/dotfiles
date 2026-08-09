local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function keymap(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == lhs then return map end
  end
end

local expected = {
  { " oo", "Open Org Inbox" },
  { " oa", "Org Agenda" },
  { " oc", "Org Capture" },
}
for _, item in ipairs(expected) do
  local map = keymap(item[1])
  check(map ~= nil, "missing Orgmode keymap " .. item[1])
  check(map and map.desc == item[2], "changed Orgmode keymap description " .. item[1])
end

local loader = require("plugins.orgmode.loader")
local first, first_error = loader.ensure_loaded(vim.api.nvim_get_current_buf())
check(first ~= nil, "Orgmode should load: " .. tostring(first_error))
local second, second_error = loader.ensure_loaded(vim.api.nvim_get_current_buf())
check(second == first, "ensure_loaded should return the same Orgmode instance")
check(second_error == nil, "second ensure_loaded call should not fail: " .. tostring(second_error))
check(vim.fn.exists(":Org") == 2, "Org command should be registered after loading")
local org_config = require("orgmode.config")
check(
  org_config.org_blank_before_new_entry.heading == false,
  "Org headings should use compact spacing"
)
check(
  org_config.mappings.org_return_uses_meta_return == true,
  "Org Enter should create list/headline continuations"
)

local capture = first.capture
local original_input = vim.ui.input
local destination_result
vim.ui.input = function(_, callback) callback("") end
capture:get_destination():next(function(value) destination_result = value end)
vim.wait(100)
vim.ui.input = original_input
check(destination_result == false, "empty Org refile destination should cancel safely")
local refile_result
first.capture:refile_headline_to_destination():next(function(value) refile_result = value end)
vim.wait(100)
check(refile_result == false, "refile without an Org headline should cancel safely")

local org_root = vim.fn.tempname()
vim.fn.mkdir(org_root, "p")
vim.fn.writefile({}, vim.fs.joinpath(org_root, "inbox.org"))
vim.env.ORG_DIRECTORY = org_root
local security = require("core.workspace_security")
check(
  security.is_root_trusted(org_root) and not security.is_trusted(org_root),
  "the Org regression fixture should be eligible for trust but not admitted yet"
)
local source_tab = vim.api.nvim_get_current_tabpage()
local tabs_before = #vim.api.nvim_list_tabpages()
require("plugins.orgmode.workspace").open()
check(security.is_trusted(org_root), "opening Org should admit its eligible root into this process")
check(#vim.api.nvim_list_tabpages() == tabs_before + 1, "opening Org should create one native tab")
check(
  require("core.workspace_tabs").root() == vim.uv.fs_realpath(org_root),
  "the new Org tab should own the configured Org workspace root"
)
check(
  vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)) == vim.uv.fs_realpath(vim.fs.joinpath(org_root, "inbox.org")),
  "opening Org should use inbox.org in the new tab"
)
local existing_org_tab = vim.api.nvim_get_current_tabpage()
local org_tabs_before_reopen = #vim.api.nvim_list_tabpages()
require("plugins.orgmode.workspace").open()
check(
  #vim.api.nvim_list_tabpages() == org_tabs_before_reopen
    and vim.api.nvim_get_current_tabpage() == existing_org_tab,
  "opening Org again should reuse the existing Org tab"
)
vim.cmd("enew")

local org_buf = vim.api.nvim_create_buf(true, false)
vim.b[org_buf].workspace_security_root = require("core.workspace_tabs").root()
vim.api.nvim_set_current_buf(org_buf)
vim.bo[org_buf].filetype = "org"
vim.api.nvim_exec_autocmds("FileType", { buffer = org_buf })
check(
  vim.bo[org_buf].indentexpr ~= "v:lua.require'nvim-treesitter'.indentexpr()",
  "generic Tree-sitter indentation must not override Orgmode"
)
vim.api.nvim_buf_delete(org_buf, { force = true })

-- A Diffview transient tab can sit immediately before the Org tab in native
-- tab order. Closing Org must not leave that transient tab active.
local tabs = require("core.workspace_tabs")
vim.cmd("tabnew")
local diffview_tab = vim.api.nvim_get_current_tabpage()
tabs.register_transient(diffview_tab, source_tab, "diffview")
vim.api.nvim_set_current_tabpage(source_tab)
require("plugins.orgmode.workspace").open()
local reopened_org_tab = vim.api.nvim_get_current_tabpage()
vim.cmd("tabclose!")
vim.wait(100)
check(
  not vim.api.nvim_tabpage_is_valid(reopened_org_tab)
    and not tabs.is_transient(vim.api.nvim_get_current_tabpage()),
  "closing Org after Diffview should not leave a transient tab active"
)

if #failures > 0 then
  io.stderr:write("Orgmode configuration test failed:\n- " .. table.concat(failures, "\n- ") .. "\n")
  vim.cmd("cquit 1")
end

print(("Orgmode configuration test passed: %d assertions"):format(assertions))
