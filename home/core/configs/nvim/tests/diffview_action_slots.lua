local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function run(args, cwd)
  local command = { "git" }
  vim.list_extend(command, args)
  local result = vim.system(command, { cwd = cwd, text = true }):wait()
  assert(result.code == 0, vim.trim(result.stderr or result.stdout or "git failed"))
end

local function wait_for_view(view)
  local file_opened = false
  if view and view.emitter and type(view.emitter.once) == "function" then
    view.emitter:once("file_open_post", function() file_opened = true end)
  end
  local ready = vim.wait(3000, function()
    if file_opened then return true end
    if not view or not view.ready or not view.panel then return false end
    if type(view.panel.cur_file) == "function" then return view.panel:cur_file() ~= nil end
    return view.panel.cur_file ~= nil
  end, 10)
  vim.wait(50)
  return ready
end

local temp_root = vim.fn.tempname()
local original_cache_home = vim.env.XDG_CACHE_HOME
vim.env.XDG_CACHE_HOME = temp_root
local actions = require("plugins.diffview.actions")
local highlights = require("plugins.diffview.review_highlights")
local repo = vim.fs.joinpath(temp_root, "repo")
local repo_b = vim.fs.joinpath(temp_root, "repo-b")
vim.fn.mkdir(repo, "p")
vim.fn.mkdir(repo_b, "p")
run({ "init", "-q", "-b", "main" }, repo)
run({ "config", "user.email", "slots@example.invalid" }, repo)
run({ "config", "user.name", "Diffview Slots Test" }, repo)
run({ "config", "commit.gpgsign", "false" }, repo)
vim.fn.writefile({ "base" }, vim.fs.joinpath(repo, "tracked.txt"))
run({ "add", "tracked.txt" }, repo)
run({ "commit", "-q", "-m", "base" }, repo)
vim.fn.writefile({ "changed" }, vim.fs.joinpath(repo, "tracked.txt"))
run({ "add", "tracked.txt" }, repo)
run({ "commit", "-q", "-m", "change" }, repo)
vim.fn.writefile({ "working tree" }, vim.fs.joinpath(repo, "tracked.txt"))
run({ "init", "-q", "-b", "main" }, repo_b)
run({ "config", "user.email", "slots@example.invalid" }, repo_b)
run({ "config", "user.name", "Diffview Slots Test" }, repo_b)
run({ "config", "commit.gpgsign", "false" }, repo_b)
vim.fn.writefile({ "base" }, vim.fs.joinpath(repo_b, "tracked.txt"))
run({ "add", "tracked.txt" }, repo_b)
run({ "commit", "-q", "-m", "base" }, repo_b)
vim.fn.writefile({ "other working tree" }, vim.fs.joinpath(repo_b, "tracked.txt"))

local source_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local working_view
local history_view
local replacement_view
local workspace_a_view
local workspace_b_view
local workspace_b_replacement
local workspace_b_tab
local workspace_a_line_history
local workspace_a_file_history
local workspace_b_line_history
local workspace_b_line_replacement
local workspace_b_file_history

local ok, err = xpcall(function()
  vim.cmd.lcd(repo)

  working_view = actions.open_working_diff()
  local working_tab = working_view and working_view.tabpage
  check(working_tab and working_tab ~= source_tab, "working-tree action should open a child tab")
  check(wait_for_view(working_view), "working-tree action should finish opening before lifecycle checks")

  vim.api.nvim_set_current_tabpage(source_tab)
  history_view = actions.open_project_history()
  local history_tab = history_view and history_view.tabpage
  check(history_tab and history_tab ~= working_tab, "different actions should retain separate Diffview tabs")
  check(wait_for_view(history_view), "history action should finish opening before lifecycle checks")
  check(vim.api.nvim_tabpage_is_valid(working_tab), "opening history must preserve the working-tree view")

  vim.api.nvim_set_current_tabpage(source_tab)
  local failed = pcall(actions.open_command, "DotfilesInvalidDiffviewCommand", { slot = "working-tree" })
  check(not failed, "an invalid replacement command should report failure")
  check(vim.api.nvim_tabpage_is_valid(working_tab), "a failed replacement must preserve the previous slot view")

  vim.api.nvim_set_current_tabpage(source_tab)
  replacement_view = actions.open_working_diff()
  local replacement_tab = replacement_view and replacement_view.tabpage
  check(replacement_tab and replacement_tab ~= working_tab, "reopening an action should create fresh context")
  check(wait_for_view(replacement_view), "replacement action should finish opening before close-order checks")
  check(not vim.api.nvim_tabpage_is_valid(working_tab), "a successful replacement should close the old slot view")
  check(vim.api.nvim_tabpage_is_valid(history_tab), "replacing one slot must preserve other action views")

  vim.api.nvim_set_current_tabpage(source_tab)
  check(actions.close(), "closing from the source should close the most recently used child")
  check(not vim.api.nvim_tabpage_is_valid(replacement_tab), "source close should target the newest action view first")
  check(vim.api.nvim_tabpage_is_valid(history_tab), "source close should remove only one child")

  check(actions.close(), "repeated source close should close the next child")
  check(not vim.api.nvim_tabpage_is_valid(history_tab), "repeated source close should drain views by recency")

  -- A Diffview action slot belongs to both its repository root and its source
  -- workspace. Opening or replacing the same action in another worktree must
  -- leave the first worktree's view and navigation target intact.
  local tabs = require("core.workspace_tabs")
  tabs.register(source_tab, repo, repo)
  vim.cmd.lcd(repo)
  workspace_a_view = actions.open_working_diff()
  local workspace_a_view_tab = workspace_a_view and workspace_a_view.tabpage
  check(wait_for_view(workspace_a_view), "workspace A Diffview should finish opening")
  check(tabs.parent(workspace_a_view_tab) == source_tab, "workspace A Diffview should retain workspace A as parent")
  local session = highlights._test.session(workspace_a_view)
  check(session ~= nil, "the working-tree view should start a source highlight session")
  local diff_win = workspace_a_view.cur_layout:get_main_win().id
  check(
    not vim.tbl_contains(vim.api.nvim__ns_get(session.namespace).wins, diff_win),
    "inline review marks should stay out of the side-by-side working-tree pane"
  )

  vim.api.nvim_set_current_tabpage(source_tab)
  vim.cmd("tabnew")
  workspace_b_tab = vim.api.nvim_get_current_tabpage()
  tabs.register(workspace_b_tab, repo_b, repo_b)
  vim.cmd.lcd(repo_b)
  workspace_b_view = actions.open_working_diff()
  local workspace_b_view_tab = workspace_b_view and workspace_b_view.tabpage
  check(wait_for_view(workspace_b_view), "workspace B Diffview should finish opening")
  check(
    tabs.parent(workspace_b_view_tab) == workspace_b_tab,
    "workspace B Diffview should retain workspace B as parent"
  )
  check(vim.api.nvim_tabpage_is_valid(workspace_a_view_tab), "opening workspace B must preserve workspace A's view")

  vim.api.nvim_set_current_tabpage(workspace_a_view_tab)
  check(actions.goto_file_edit(), "Diffview file navigation should open the selected file")
  check(
    vim.api.nvim_get_current_tabpage() == source_tab,
    "Diffview file navigation should return to its registered parent, not another worktree"
  )
  check(
    vim.api.nvim_buf_get_name(0) == (vim.uv.fs_realpath(vim.fs.joinpath(repo, "tracked.txt")) or ""),
    "Diffview file navigation should keep workspace A's path in workspace A"
  )
  local source_buf = vim.api.nvim_get_current_buf()
  check(
    vim.tbl_contains(vim.api.nvim__ns_get(session.namespace).wins, vim.api.nvim_get_current_win()),
    "inline review marks should be visible in the source window"
  )
  check(
    vim.wait(3000, function()
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(source_buf, session.namespace, 0, -1, { details = true })) do
        if mark[4].hl_group == "DiffText" then return true end
      end
      return false
    end, 10),
    "editing the selected Diffview file should show inline changes"
  )
  check(vim.api.nvim_tabpage_is_valid(workspace_b_view_tab), "workspace A navigation must preserve workspace B's view")

  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  workspace_b_replacement = actions.open_working_diff()
  local workspace_b_replacement_tab = workspace_b_replacement and workspace_b_replacement.tabpage
  check(wait_for_view(workspace_b_replacement), "workspace B replacement should finish opening")
  check(not vim.api.nvim_tabpage_is_valid(workspace_b_view_tab), "workspace B should replace only its own action slot")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_view_tab), "workspace B replacement must preserve workspace A's slot")

  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  check(actions.close(), "workspace B should close its own latest child")
  check(not vim.api.nvim_tabpage_is_valid(workspace_b_replacement_tab), "workspace B close should remove its child")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_view_tab), "workspace B close must preserve workspace A's child")

  vim.api.nvim_set_current_tabpage(source_tab)
  check(actions.close(), "workspace A should still be able to close its child")
  check(not vim.api.nvim_tabpage_is_valid(workspace_a_view_tab), "workspace A close should remove workspace A's child")
  check(
    #vim.api.nvim_buf_get_extmarks(source_buf, session.namespace, 0, -1, {}) == 0,
    "closing the working-tree view should clear inline changes from its source buffer"
  )

  vim.api.nvim_set_current_tabpage(source_tab)
  vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(repo, "tracked.txt")))
  workspace_a_line_history = actions.open_line_history()
  local workspace_a_line_tab = workspace_a_line_history and workspace_a_line_history.tabpage
  check(wait_for_view(workspace_a_line_history), "workspace A line history should finish opening")
  vim.api.nvim_set_current_tabpage(source_tab)
  workspace_a_file_history = actions.open_file_history()
  local workspace_a_file_tab = workspace_a_file_history and workspace_a_file_history.tabpage
  check(wait_for_view(workspace_a_file_history), "workspace A file history should finish opening")

  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(repo_b, "tracked.txt")))
  workspace_b_line_history = actions.open_line_history()
  local workspace_b_line_tab = workspace_b_line_history and workspace_b_line_history.tabpage
  check(wait_for_view(workspace_b_line_history), "workspace B line history should finish opening")
  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  workspace_b_file_history = actions.open_file_history()
  local workspace_b_file_tab = workspace_b_file_history and workspace_b_file_history.tabpage
  check(wait_for_view(workspace_b_file_history), "workspace B file history should finish opening")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_line_tab), "workspace B line history must preserve workspace A's")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_file_tab), "workspace B file history must preserve workspace A's")
  check(tabs.parent(workspace_b_line_tab) == workspace_b_tab, "workspace B line history should retain workspace B")
  check(tabs.parent(workspace_b_file_tab) == workspace_b_tab, "workspace B file history should retain workspace B")

  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  workspace_b_line_replacement = actions.open_line_history()
  local workspace_b_line_replacement_tab = workspace_b_line_replacement and workspace_b_line_replacement.tabpage
  check(wait_for_view(workspace_b_line_replacement), "workspace B line-history replacement should finish opening")
  check(
    not vim.api.nvim_tabpage_is_valid(workspace_b_line_tab),
    "workspace B should replace only its line-history slot"
  )
  check(vim.api.nvim_tabpage_is_valid(workspace_b_file_tab), "replacing line history must preserve file history")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_line_tab), "workspace B line replacement must preserve workspace A")

  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  check(actions.close(), "workspace B should close its latest history child")
  check(
    not vim.api.nvim_tabpage_is_valid(workspace_b_line_replacement_tab),
    "workspace B should close its line-history replacement first"
  )
  check(vim.api.nvim_tabpage_is_valid(workspace_b_file_tab), "workspace B close should preserve its other history slot")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_file_tab), "workspace B close must preserve workspace A's history")

  vim.api.nvim_set_current_tabpage(source_tab)
  check(actions.close(), "workspace A should close its latest history child")
  check(not vim.api.nvim_tabpage_is_valid(workspace_a_file_tab), "workspace A should close file history first")
  check(vim.api.nvim_tabpage_is_valid(workspace_a_line_tab), "workspace A close should preserve its line history")
  check(
    vim.api.nvim_tabpage_is_valid(workspace_b_file_tab),
    "workspace A close must preserve workspace B's file history"
  )

  check(actions.close(), "workspace A should close its remaining line history")
  check(not vim.api.nvim_tabpage_is_valid(workspace_a_line_tab), "workspace A line history should close independently")
  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  check(actions.close(), "workspace B should close its remaining file history")
  check(not vim.api.nvim_tabpage_is_valid(workspace_b_file_tab), "workspace B file history should close independently")
end, debug.traceback)

for _, view in ipairs({
  workspace_b_line_replacement,
  workspace_b_file_history,
  workspace_b_line_history,
  workspace_a_file_history,
  workspace_a_line_history,
  workspace_b_replacement,
  workspace_b_view,
  workspace_a_view,
  replacement_view,
  history_view,
  working_view,
}) do
  local tabpage = view and view.tabpage
  if tabpage and vim.api.nvim_tabpage_is_valid(tabpage) then
    vim.api.nvim_set_current_tabpage(tabpage)
    pcall(vim.cmd, "DiffviewClose")
  end
end
if workspace_b_tab and vim.api.nvim_tabpage_is_valid(workspace_b_tab) then
  vim.api.nvim_set_current_tabpage(workspace_b_tab)
  pcall(vim.cmd, "tabclose!")
end
if vim.api.nvim_tabpage_is_valid(source_tab) then vim.api.nvim_set_current_tabpage(source_tab) end
pcall(vim.cmd.lcd, original_cwd)
vim.env.XDG_CACHE_HOME = original_cache_home
vim.wait(200)
vim.api.nvim_create_autocmd("VimLeave", {
  once = true,
  callback = function() vim.fn.delete(temp_root, "rf") end,
})
if not ok then error(err) end

if #failures > 0 then
  io.stderr:write(
    ("Diffview action slot test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Diffview action slot test passed: %d assertions"):format(assertions))
