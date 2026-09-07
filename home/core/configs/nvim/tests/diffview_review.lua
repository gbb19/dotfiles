local review = require("plugins.diffview.review")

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
  return vim.trim(result.stdout or "")
end

local temp_root = ("/tmp/nvim-diffview-review-%d-%d"):format(vim.fn.getpid(), vim.uv.hrtime())
local repo = vim.fs.joinpath(temp_root, "repo")
local state_root = vim.fs.joinpath(temp_root, "state")
vim.fn.mkdir(repo, "p")
review._test.set_storage_root(state_root)

run({ "init", "-q" }, repo)
run({ "config", "user.email", "review@example.invalid" }, repo)
run({ "config", "user.name", "Review Test" }, repo)
run({ "config", "commit.gpgsign", "false" }, repo)
vim.fn.writefile({ "base" }, vim.fs.joinpath(repo, "review.txt"))
run({ "add", "review.txt" }, repo)
run({ "commit", "-q", "-m", "base" }, repo)
local base = run({ "rev-parse", "HEAD" }, repo)

run({ "checkout", "-q", "-b", "feature/review" }, repo)
vim.fn.writefile({ "feature" }, vim.fs.joinpath(repo, "review.txt"))
run({ "add", "review.txt" }, repo)
run({ "commit", "-q", "-m", "change reviewed file" }, repo)
local head = run({ "rev-parse", "HEAD" }, repo)

local current_files
local function make_view()
  local emitter = {}
  function emitter:on(event, callback)
    if event == "files_updated" then self.files_updated = callback end
  end
  local panel = {}
  function panel:ordered_file_list() return current_files end
  return {
    adapter = { ctx = { toplevel = repo } },
    emitter = emitter,
    files = {},
    left = { commit = base },
    right = { commit = head },
    rev_arg = "main...feature/review",
    panel = panel,
  }
end

local reviewed_file = {
  kind = "working",
  status = "M",
  path = "review.txt",
  oldpath = "review.txt",
  revs = {
    a = { commit = base },
    b = { commit = head },
  },
}
current_files = { reviewed_file }

local function refresh(view)
  local done = false
  review.refresh(view, function() done = true end)
  check(vim.wait(3000, function() return done end, 10), "review refresh should finish")
end

local function toggle(view)
  local done, marked, detail = false, nil, nil
  review.toggle(view, reviewed_file, function(value, error)
    marked, detail, done = value, error, true
  end)
  check(vim.wait(3000, function() return done end, 10), "review toggle should finish")
  check(detail == nil, "review toggle failed: " .. tostring(detail))
  return marked
end

local view = make_view()
refresh(view)
check(toggle(view), "first toggle should mark the file reviewed")
check(review.is_reviewed(view, reviewed_file), "marked file should be reviewed in the active view")
local reviewed, total = review.progress(view)
check(reviewed == 1 and total == 1, "review progress should count the marked file")

local state_path = review._test.state_path(view)
check(type(state_path) == "string" and vim.fn.filereadable(state_path) == 1, "review state should persist to disk")
local state_stat = state_path and vim.uv.fs_stat(state_path)
check(state_stat and state_stat.mode % 512 == 384, "review state should be private (0600)")

review._test.reset_runtime()
view = make_view()
local event_refreshes = 0
review.attach(view, function(session)
  if not session.validating then event_refreshes = event_refreshes + 1 end
end)
check(
  vim.wait(3000, function() return event_refreshes > 0 end, 10),
  "attaching a real view lifecycle should complete its initial refresh"
)
check(review.is_reviewed(view, reviewed_file), "review mark should survive a new runtime")

vim.fn.writefile({ "unrelated" }, vim.fs.joinpath(repo, "other.txt"))
run({ "add", "other.txt" }, repo)
run({ "commit", "-q", "-m", "unrelated commit" }, repo)
head = run({ "rev-parse", "HEAD" }, repo)
reviewed_file.revs.b.commit = head
view.right.commit = head
refresh(view)
check(
  review.is_reviewed(view, reviewed_file),
  "an unrelated commit should preserve a reviewed file whose endpoint blobs did not change"
)

vim.fn.writefile({ "feature changed again" }, vim.fs.joinpath(repo, "review.txt"))
run({ "add", "review.txt" }, repo)
run({ "commit", "-q", "-m", "change reviewed diff" }, repo)
head = run({ "rev-parse", "HEAD" }, repo)
reviewed_file.revs.b.commit = head
view.right.commit = head
local before_event = event_refreshes
view.emitter.files_updated()
check(
  vim.wait(3000, function() return event_refreshes > before_event end, 10),
  "Diffview files_updated should trigger fingerprint revalidation"
)
check(not review.is_reviewed(view, reviewed_file), "a commit that changes the reviewed diff should invalidate its mark")
reviewed, total = review.progress(view)
check(reviewed == 0 and total == 1, "invalidated files should return to unreviewed progress")

check(toggle(view), "the changed diff should be reviewable again")
local added_file = {
  kind = "working",
  status = "A",
  path = "added.txt",
  oldpath = "added.txt",
  revs = {
    a = { commit = base },
    b = { commit = head },
  },
}
vim.fn.writefile({ "added" }, vim.fs.joinpath(repo, "added.txt"))
run({ "add", "added.txt" }, repo)
run({ "commit", "-q", "-m", "add another file" }, repo)
head = run({ "rev-parse", "HEAD" }, repo)
reviewed_file.revs.b.commit = head
added_file.revs.b.commit = head
view.right.commit = head
current_files = { reviewed_file, added_file }
refresh(view)
reviewed, total = review.progress(view)
check(reviewed == 1 and total == 2, "newly added diff files should appear as unreviewed")
check(review.next_unreviewed(view, reviewed_file) == added_file, "next review navigation should skip reviewed files")

current_files = { added_file }
refresh(view)
reviewed, total = review.progress(view)
check(reviewed == 0 and total == 1, "files removed from the diff should no longer count toward progress")

review._test.reset_runtime()

require("plugins.diffview")
local diffview_config = require("diffview.config").get_config()
check(diffview_config.use_icons == false, "Diffview should not require nvim-web-devicons")
check(type(diffview_config.hooks.view_opened) == "function", "Diffview should attach persistent review state on open")
check(type(diffview_config.hooks.view_closed) == "function", "Diffview should preserve review position before close")
check(
  type(diffview_config.hooks.diff_buf_win_enter) == "function",
  "Diffview should configure every displayed diff window"
)

local diff_win = vim.api.nvim_get_current_win()
vim.wo[diff_win].foldenable = true
diffview_config.hooks.diff_buf_win_enter(vim.api.nvim_get_current_buf(), diff_win, {})
check(vim.wo[diff_win].foldenable == false, "Diffview should show the full file whenever a diff buffer is displayed")

local function has_mapping(group, lhs, description)
  for _, mapping in ipairs(diffview_config.keymaps[group] or {}) do
    if mapping[2] == lhs and mapping[4] and mapping[4].desc == description then return true end
  end
  return false
end

local function find_mapping(group, lhs, description)
  for _, mapping in ipairs(diffview_config.keymaps[group] or {}) do
    if mapping[2] == lhs and mapping[4] and mapping[4].desc == description then return mapping end
  end
end

check(has_mapping("file_panel", "v", "Toggle file reviewed status"), "file panel should retain its review toggle")
check(has_mapping("file_panel", "<M-u>", "Select unreviewed file"), "file panel should expose unreviewed navigation")
check(has_mapping("file_panel", "<M-r>", "Resume code review"), "file panel should expose review resume")
check(has_mapping("file_panel", "K", "Show file details"), "file panel should expose full file details")

local panel_details = find_mapping("file_panel", "K", "Show file details")
local diffview_lib = require("diffview.lib")
local original_get_current_view = diffview_lib.get_current_view
local hover = require("core.hover")
local original_open_floating_preview = hover.open_floating_preview
local detail_item
local detail_popup
diffview_lib.get_current_view = function()
  return {
    panel = {
      is_focused = function() return true end,
      get_item_at_cursor = function() return detail_item end,
    },
  }
end
hover.open_floating_preview = function(lines, syntax, opts)
  detail_popup = { lines = lines, syntax = syntax, opts = opts }
end

local function popup_has(expected) return detail_popup and vim.tbl_contains(detail_popup.lines, expected) end

detail_item = {
  path = "src/features/merge/a-very-long-conflicting-file-name.lua",
  kind = "conflicting",
  status = "U",
  stats = { conflicts = 0 },
}
local details_ok, details_error = pcall(panel_details[3])
check(details_ok, "file details popup should succeed: " .. tostring(details_error))
check(
  popup_has("Path: src/features/merge/a-very-long-conflicting-file-name.lua"),
  "file details should show the full repository-relative path"
)
check(popup_has("Git section: Conflicting"), "file details should identify the conflicting section")
check(popup_has("Git status: U"), "file details should show the Git status code")
check(popup_has("Conflict markers: resolved ✓"), "file details should expose Diffview's resolved marker")
check(detail_popup.opts.title == " File Details ", "file details popup should use a descriptive title")

detail_item.stats.conflicts = 3
panel_details[3]()
check(popup_has("Conflict markers: 3 remaining"), "file details should show the remaining conflict count")

detail_item.stats = nil
panel_details[3]()
check(
  popup_has("Conflict markers: not checked yet"),
  "file details should not claim resolution before Diffview counts conflict markers"
)

diffview_lib.get_current_view = original_get_current_view
hover.open_floating_preview = original_open_floating_preview

local panel_toggle = find_mapping("file_panel", "v", "Toggle file reviewed status")
local original_toggle = review.toggle
local original_next_unreviewed = review.next_unreviewed
local selected_file
local selected_focus
local selected_highlight
local current_file = { path = "current.lua" }
local next_file = { path = "next.lua" }
diffview_lib.get_current_view = function()
  return {
    panel = { is_focused = function() return true end },
    infer_cur_file = function() return current_file end,
    set_file = function(_, file, focus, highlight)
      selected_file = file
      selected_focus = focus
      selected_highlight = highlight
    end,
  }
end
review.toggle = function(_, _, callback) callback(true) end
review.next_unreviewed = function() return next_file end
local panel_toggle_ok, panel_toggle_error = pcall(panel_toggle[3])
diffview_lib.get_current_view = original_get_current_view
review.toggle = original_toggle
review.next_unreviewed = original_next_unreviewed
check(panel_toggle_ok, "file panel review toggle should succeed: " .. tostring(panel_toggle_error))
check(selected_file == next_file, "file panel review toggle should advance to the next unreviewed file")
check(selected_focus == false, "file panel review toggle should keep focus in the panel")
check(selected_highlight == true, "file panel review toggle should highlight the next unreviewed file")

local view_gf = find_mapping("view", "gf", "Open file for editing (pre-diffview window)")
local diffview_navigation = require("plugins.diffview.navigation")
local notify = require("core.notify")
local original_goto_file_edit = diffview_navigation.goto_file_edit
local original_notify = notify.notify
local notification
diffview_navigation.goto_file_edit = function() error("forced Diffview action failure") end
notify.notify = function(...) notification = { n = select("#", ...), ... } end
local callback_ok, callback_error = pcall(view_gf[3])
diffview_navigation.goto_file_edit = original_goto_file_edit
notify.notify = original_notify
check(callback_ok, "Diffview action errors should be converted to notifications: " .. tostring(callback_error))
check(
  notification and notification.n == 2 and notification[1] == "diffview_action_failed",
  "Diffview error normalization must not pass gsub's replacement count as notify opts"
)
check(
  type(notification and notification[2]) == "string"
    and notification[2]:find("forced Diffview action failure", 1, true) ~= nil,
  "Diffview action notifications should retain the original error detail"
)

local source_tab = vim.api.nvim_get_current_tabpage()
local workspace_tabs = require("core.workspace_tabs")
local source_root = workspace_tabs.root(source_tab)
local opened, open_error = pcall(function() require("plugins.diffview.actions").open_command("DiffviewOpen") end)
check(opened, "Diffview should open through the transient-tab wrapper: " .. tostring(open_error))
local diffview_tab = vim.api.nvim_get_current_tabpage()
check(diffview_tab ~= source_tab, "Diffview should retain its native child tab")
check(workspace_tabs.is_transient(diffview_tab), "a real Diffview tab should be transient")
check(workspace_tabs.parent(diffview_tab) == source_tab, "a real Diffview tab should retain its source")
check(workspace_tabs.root(diffview_tab) == source_root, "a real Diffview tab should inherit its root")
local diffview_actions_module = require("plugins.diffview.actions")
check(diffview_actions_module.close(), "closing Diffview from its child tab should succeed")
check(
  vim.wait(1000, function() return not vim.api.nvim_tabpage_is_valid(diffview_tab) end, 20),
  "closing Diffview should remove its transient child tab"
)
check(
  vim.api.nvim_get_current_tabpage() == source_tab,
  "closing Diffview should return focus to its source workspace tab"
)

diffview_actions_module.open_command("DiffviewOpen")
local reopened_diffview_tab = vim.api.nvim_get_current_tabpage()
vim.api.nvim_set_current_tabpage(source_tab)
check(diffview_actions_module.close(), "closing Diffview from its parent tab should succeed")
check(
  vim.wait(1000, function() return not vim.api.nvim_tabpage_is_valid(reopened_diffview_tab) end, 20),
  "closing from the parent should still remove its transient Diffview tab"
)
check(
  vim.api.nvim_get_current_tabpage() == source_tab,
  "closing from the parent should keep focus on the source workspace tab"
)
vim.cmd("tabnew")
local survivor_tab = vim.api.nvim_get_current_tabpage()
vim.api.nvim_set_current_tabpage(source_tab)
local quit_keys = vim.api.nvim_replace_termcodes(":q<CR>", true, false, true)
vim.api.nvim_feedkeys(quit_keys, "xt", false)
check(not vim.api.nvim_tabpage_is_valid(source_tab), "quitting a Diffview parent should close its workspace tab")
check(
  vim.wait(1000, function() return not vim.api.nvim_tabpage_is_valid(diffview_tab) end, 20),
  "quitting a real Diffview parent should close its transient child"
)
check(vim.api.nvim_tabpage_is_valid(survivor_tab), "cascading Diffview close should preserve unrelated tabs")
check(
  require("plugins.diffview.actions")._find_tab(source_root) == nil,
  "cascading close should remove the real Diffview view from root-scoped lookup"
)

vim.fn.delete(temp_root, "rf")
review._test.set_storage_root(nil)
review._test.reset_runtime()

if #failures > 0 then
  io.stderr:write(
    ("Diffview review test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Diffview review test passed: %d assertions"):format(assertions))
