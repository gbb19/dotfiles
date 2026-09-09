local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local indicators = require("plugins.bufferline.workspace_tabs")
local session = require("core.workspace_session")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function selected_label(items)
  for _, item in ipairs(items) do
    if item.link == "BufferLineTabSelected" then return item.text end
  end
end

local function quit_closes_tab()
  local tabpage = vim.api.nvim_get_current_tabpage()
  local keys = vim.api.nvim_replace_termcodes(":q<CR>", true, false, true)
  vim.api.nvim_feedkeys(keys, "xt", false)
  return not vim.api.nvim_tabpage_is_valid(tabpage)
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local owner_root = tabs.root(original_tab)
local temp_root = vim.fn.tempname()
local worktree_root = vim.fs.joinpath(temp_root, "repo-diffview-worktree")
vim.fn.mkdir(vim.fs.joinpath(worktree_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(worktree_root, ".git", "HEAD"))
worktree_root = vim.uv.fs_realpath(worktree_root)
local worktree_tab
local owner_diffview
local worktree_diffview

local ok, err = xpcall(function()
  check(security.admit_root(worktree_root, { once = true }), "the transient-tab worktree should be admitted")
  vim.cmd("tabnew")
  worktree_tab = vim.api.nvim_get_current_tabpage()
  check(security.set_tab_dir(worktree_root, worktree_root), "the worktree fixture should receive a trusted tcd")

  tabs.with_transient("diffview", function() vim.cmd("tabnew") end)
  worktree_diffview = vim.api.nvim_get_current_tabpage()
  vim.bo.filetype = "DiffviewFiles"
  check(tabs.is_transient(worktree_diffview), "a pending Diffview tab should be registered as transient")
  check(tabs.kind(worktree_diffview) == "diffview", "the transient tab should retain its plugin kind")
  check(tabs.parent(worktree_diffview) == worktree_tab, "the transient tab should retain its source workspace")
  check(tabs.root(worktree_diffview) == worktree_root, "the transient tab should inherit its worktree root")
  check(tabs.cwd(worktree_diffview) == worktree_root, "the transient tab should inherit its worktree cwd")
  check(tabs.effective_workspace_tab() == worktree_tab, "the transient tab should select its parent workspace")
  check(tabs.find(worktree_root) == worktree_tab, "workspace lookup must not return its Diffview child")

  local workspace_tabs = tabs.workspace_tabpages()
  check(#workspace_tabs == 2, "workspace tab enumeration should exclude Diffview")
  local rendered = indicators.render()
  check(#rendered == 6, "two workspaces should render two three-part indicators")
  check(
    selected_label(rendered) and selected_label(rendered):find("repo-diffview-worktree", 1, true),
    "Diffview should keep its parent worktree indicator selected"
  )
  local transient_saved, transient_error = session.save({ quiet = true })
  check(
    not transient_saved and transient_error:find("transient plugin views", 1, true),
    "workspace sessions should refuse transient tabs explicitly"
  )

  tabs.cycle(1)
  check(vim.api.nvim_get_current_tabpage() == original_tab, "]t from worktree Diffview should cycle to primary")
  tabs.cycle(1)
  check(vim.api.nvim_get_current_tabpage() == worktree_diffview, "]t should navigate to worktree's active Diffview")
  tabs.cycle(-1)
  check(vim.api.nvim_get_current_tabpage() == original_tab, "[t should navigate to the previous workspace")

  vim.api.nvim_set_current_tabpage(original_tab)
  tabs.with_transient("diffview", function() vim.cmd("tabnew") end)
  owner_diffview = vim.api.nvim_get_current_tabpage()
  vim.bo.filetype = "DiffviewFileHistory"
  check(tabs.parent(owner_diffview) == original_tab, "primary Diffview should attach to primary")
  check(
    selected_label(indicators.render()) and selected_label(indicators.render()):find("primary", 1, true),
    "primary should remain selected while its Diffview child is active"
  )

  local diffview_actions = require("plugins.diffview.actions")
  check(diffview_actions._find_tab(owner_root) == owner_diffview, "Diffview lookup should find the primary view")
  check(
    diffview_actions._find_tab(worktree_root) == worktree_diffview,
    "Diffview lookup should keep a separate view for the worktree root"
  )

  -- g<Tab> / toggle_alternate scoping tests
  vim.api.nvim_set_current_tabpage(original_tab)
  tabs.toggle_alternate()
  check(
    vim.api.nvim_get_current_tabpage() == owner_diffview,
    "toggle_alternate from primary should focus primary's Diffview child"
  )
  tabs.toggle_alternate()
  check(
    vim.api.nvim_get_current_tabpage() == original_tab,
    "toggle_alternate from primary Diffview should return to primary workspace"
  )

  vim.api.nvim_set_current_tabpage(worktree_tab)
  tabs.toggle_alternate()
  check(
    vim.api.nvim_get_current_tabpage() == worktree_diffview,
    "toggle_alternate from worktree should focus worktree's Diffview child, not primary"
  )
  tabs.toggle_alternate()
  check(
    vim.api.nvim_get_current_tabpage() == worktree_tab,
    "toggle_alternate from worktree Diffview should return to worktree workspace"
  )

  -- [t and ]t switch to the target workspace's active view (Diffview or editor)
  vim.api.nvim_set_current_tabpage(original_tab)
  tabs.toggle_alternate() -- focus owner_diffview
  vim.api.nvim_set_current_tabpage(worktree_tab)
  tabs.toggle_alternate() -- focus worktree_diffview

  tabs.cycle(1)
  check(
    vim.api.nvim_get_current_tabpage() == owner_diffview,
    "]t from worktree Diffview should switch to primary Diffview"
  )
  tabs.cycle(1)
  check(
    vim.api.nvim_get_current_tabpage() == worktree_diffview,
    "]t from primary Diffview should switch back to worktree Diffview"
  )

  -- When leaving a workspace while viewing its normal buffer (via g<Tab>), returning should land on normal buffer
  vim.api.nvim_set_current_tabpage(owner_diffview)
  tabs.toggle_alternate() -- toggle to primary normal buffer
  check(vim.api.nvim_get_current_tabpage() == original_tab, "toggle should return to primary normal buffer")

  tabs.cycle(1) -- switch to worktree
  check(
    vim.api.nvim_get_current_tabpage() == worktree_diffview,
    "]t should land on worktree Diffview (since worktree was left on Diffview)"
  )

  tabs.cycle(-1) -- switch back to primary
  check(
    vim.api.nvim_get_current_tabpage() == original_tab,
    "[t should land on primary normal buffer (since primary was left on normal buffer)"
  )

  tabs.toggle_alternate() -- toggle back to primary Diffview
  check(vim.api.nvim_get_current_tabpage() == owner_diffview, "toggle should return to primary Diffview")

  -- When worktree Diffview is closed via <leader>gx / close(), primary Diffview must remain intact
  vim.api.nvim_set_current_tabpage(worktree_diffview)
  vim.cmd("tabclose")
  check(not vim.api.nvim_tabpage_is_valid(worktree_diffview), "worktree Diffview should be closed")
  check(vim.api.nvim_tabpage_is_valid(owner_diffview), "primary Diffview must remain alive and intact")

  -- Navigating back to primary should land directly on primary Diffview
  tabs.cycle(-1)
  check(
    vim.api.nvim_get_current_tabpage() == owner_diffview,
    "[t from worktree should land on intact primary Diffview"
  )
  tabs.cycle(1)
  check(
    vim.api.nvim_get_current_tabpage() == worktree_tab,
    "]t from primary Diffview should land on worktree workspace editor"
  )

  -- Reopen worktree Diffview for split-closing test
  vim.api.nvim_set_current_tabpage(worktree_tab)
  tabs.with_transient("diffview", function() vim.cmd("tabnew") end)
  worktree_diffview = vim.api.nvim_get_current_tabpage()
  vim.bo.filetype = "DiffviewFiles"

  vim.api.nvim_set_current_tabpage(worktree_tab)
  vim.cmd("split")
  check(not quit_closes_tab(), ":q with another split should keep the parent workspace tab")
  check(vim.api.nvim_tabpage_is_valid(worktree_diffview), "closing only one parent split must keep its Diffview child")
  check(quit_closes_tab(), ":q on the parent's final window should close the workspace tab")
  check(
    vim.wait(1000, function() return not vim.api.nvim_tabpage_is_valid(worktree_diffview) end, 20),
    "closing a workspace tab should also close its Diffview child"
  )
  check(
    vim.api.nvim_tabpage_is_valid(owner_diffview),
    "closing one workspace must preserve another workspace's Diffview child"
  )
  check(diffview_actions._find_tab(worktree_root) == nil, "closed Diffview children must leave no reusable view tab")
end, debug.traceback)

for _, tabpage in ipairs({ owner_diffview, worktree_diffview, worktree_tab }) do
  if tabpage and vim.api.nvim_tabpage_is_valid(tabpage) then
    vim.api.nvim_set_current_tabpage(tabpage)
    pcall(vim.cmd, "tabclose!")
  end
end
if vim.api.nvim_tabpage_is_valid(original_tab) then vim.api.nvim_set_current_tabpage(original_tab) end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Workspace transient tab tests passed: %d assertions"):format(assertions))
