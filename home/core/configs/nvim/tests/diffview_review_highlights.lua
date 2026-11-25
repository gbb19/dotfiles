local highlights = require("plugins.diffview.review_highlights")
local diff = require("core.diff")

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

local function write(path, lines) vim.fn.writefile(lines, path) end

local function load(path)
  local bufnr = vim.fn.bufadd(path)
  vim.fn.bufload(bufnr)
  return bufnr
end

local function marks(bufnr, namespace) return vim.api.nvim_buf_get_extmarks(bufnr, namespace, 0, -1, { details = true }) end

local function has_group(bufnr, namespace, group, row)
  for _, mark in ipairs(marks(bufnr, namespace)) do
    if (row == nil or mark[2] == row) and mark[4].hl_group == group then return true end
  end
  return false
end

local function deleted_text(bufnr, namespace)
  local result = {}
  for _, mark in ipairs(marks(bufnr, namespace)) do
    for _, line in ipairs(mark[4].virt_lines or {}) do
      for _, chunk in ipairs(line) do
        if chunk[2] == "DiffDelete" then result[#result + 1] = chunk[1] end
      end
    end
  end
  return table.concat(result, "\n")
end

local function make_view()
  local emitter = {}
  function emitter:on(event, callback) self[event] = callback end
  return { emitter = emitter }
end

local configured_diffopts = vim.opt.diffopt:get()
check(vim.tbl_contains(configured_diffopts, "algorithm:histogram"), "native diff should use histogram alignment")
check(
  vim.tbl_contains(configured_diffopts, "linematch:60"),
  "native diff should line-match review hunks up to 60 lines"
)
check(
  not vim.tbl_contains(configured_diffopts, "linematch:40"),
  "the inherited linematch value should not remain active"
)
check(vim.tbl_contains(configured_diffopts, "indent-heuristic"), "native diff should retain the indent heuristic")

local alignment_base, alignment_current = {}, { "inserted line" }
for index = 1, 20 do
  alignment_base[#alignment_base + 1] = ("item %02d old"):format(index)
  alignment_current[#alignment_current + 1] = ("item %02d new"):format(index)
end
local aligned_hunks =
  vim.text.diff(table.concat(alignment_base, "\n"), table.concat(alignment_current, "\n"), diff.indices_options())
check(
  vim.deep_equal(aligned_hunks[1], { 0, 0, 1, 1 }),
  "shared diff alignment should isolate a leading addition from nearby changed lines"
)

local temp_root = ("/tmp/nvim-diffview-highlights-%d-%d"):format(vim.fn.getpid(), vim.uv.hrtime())
local repo = vim.fs.joinpath(temp_root, "repo")
local other_repo = vim.fs.joinpath(temp_root, "other")
vim.fn.mkdir(repo, "p")
vim.fn.mkdir(other_repo, "p")

run({ "init", "-q", "-b", "main" }, repo)
run({ "config", "user.email", "review@example.invalid" }, repo)
run({ "config", "user.name", "Review Test" }, repo)
run({ "config", "commit.gpgsign", "false" }, repo)
write(vim.fs.joinpath(repo, ".gitignore"), { "ignored.txt" })
write(vim.fs.joinpath(repo, "review.txt"), { "same", "old value", "delete me", "tail" })
write(vim.fs.joinpath(repo, "rename-old.txt"), { "keep one", "rename old", "keep two" })
run({ "add", "." }, repo)
run({ "commit", "-q", "-m", "base" }, repo)
run({ "switch", "-q", "-c", "feature/review" }, repo)

write(vim.fs.joinpath(repo, "review.txt"), { "same", "new value", "tail", "appended" })
run({ "mv", "rename-old.txt", "rename-new.txt" }, repo)
write(vim.fs.joinpath(repo, "rename-new.txt"), { "keep one", "rename changed", "keep two" })
run({ "add", "." }, repo)
run({ "commit", "-q", "-m", "feature changes" }, repo)
local feature_commit = run({ "rev-parse", "HEAD" }, repo)
write(vim.fs.joinpath(repo, "untracked.txt"), { "untracked" })
write(vim.fs.joinpath(repo, "ignored.txt"), { "ignored" })

run({ "init", "-q" }, other_repo)
write(vim.fs.joinpath(other_repo, "other.txt"), { "other" })

local review_buf = load(vim.fs.joinpath(repo, "review.txt"))
local rename_buf = load(vim.fs.joinpath(repo, "rename-new.txt"))
local untracked_buf = load(vim.fs.joinpath(repo, "untracked.txt"))
local ignored_buf = load(vim.fs.joinpath(repo, "ignored.txt"))
local other_buf = load(vim.fs.joinpath(other_repo, "other.txt"))

local unborn_view = make_view()
highlights.start(unborn_view, { root = other_repo, base = "HEAD", base_mode = "working-tree" })
local unborn_session = highlights._test.session(unborn_view)
check(
  vim.wait(5000, function() return has_group(other_buf, unborn_session.namespace, "DiffAdd", 0) end, 10),
  "a working-tree review before the first commit should highlight files as additions"
)
highlights.stop(unborn_view)

local gitsigns_ok, gitsigns_config = pcall(require, "gitsigns.config")
local original_gitsigns_base = gitsigns_ok and gitsigns_config.config.base or nil

local view = make_view()
check(highlights.start(view, { root = repo, base = "main" }), "branch review highlight session should start")
check(
  vim.wait(5000, function()
    local session = highlights._test.session(view)
    if not session or not session.base then return false end
    local namespace = session.namespace
    return #marks(review_buf, namespace) > 0
      and #marks(rename_buf, namespace) > 0
      and #marks(untracked_buf, namespace) > 0
  end, 10),
  "branch review buffers should render asynchronously"
)

local session = highlights._test.session(view)
local namespace = session.namespace
check(has_group(review_buf, namespace, "DiffChange", 1), "modified lines should use DiffChange")
check(has_group(review_buf, namespace, "DiffText", 1), "modified text spans should use DiffText")
check(has_group(review_buf, namespace, "DiffAdd", 3), "appended lines should use DiffAdd")
check(
  deleted_text(review_buf, namespace):find("%- delete me", 1, false) ~= nil,
  "removed content should be shown as DiffDelete virtual lines"
)
check(has_group(rename_buf, namespace, "DiffChange", 1), "renamed files should diff against their old path")
check(not has_group(rename_buf, namespace, "DiffAdd", 1), "renamed files should not render as entirely new")
check(has_group(untracked_buf, namespace, "DiffAdd", 0), "untracked files should render as additions")
check(#marks(ignored_buf, namespace) == 0, "ignored files should not receive branch review highlights")
check(#marks(other_buf, namespace) == 0, "buffers outside the review root should not receive highlights")
check(
  not gitsigns_ok or gitsigns_config.config.base == original_gitsigns_base,
  "review highlights must not change the Gitsigns base"
)

local original_diffview_lib = package.loaded["diffview.lib"]
package.loaded["diffview.lib"] = { get_current_view = function() return view end }
local toggled, hidden = highlights.toggle_all(other_buf)
package.loaded["diffview.lib"] = original_diffview_lib
check(toggled and hidden, "review highlight toggle should resolve and hide the session from its Diffview tab")
check(#marks(review_buf, namespace) == 0, "hiding a review should clear the current source buffer")
check(#marks(rename_buf, namespace) == 0, "hiding a review should clear renamed-file highlights")
check(#marks(untracked_buf, namespace) == 0, "hiding a review should clear untracked-file highlights")

vim.api.nvim_exec_autocmds("TextChanged", { buf = review_buf })
local original_system = vim.system
local deferred_diff_callbacks = {}
local early_blob_reads = {}
vim.system = function(command, opts, callback)
  local is_review_git = type(command) == "table"
    and command[1] == "git"
    and command[2] == "-c"
    and command[3] == "core.quotepath=false"
    and command[4] == "--no-pager"
    and type(opts) == "table"
    and opts.cwd == session.root
  if is_review_git and vim.tbl_contains(command, "show") then
    early_blob_reads[#early_blob_reads + 1] = table.concat(command, " ")
  end
  if is_review_git and vim.tbl_contains(command, "--name-status") and type(callback) == "function" then
    return original_system(command, opts, function(result)
      deferred_diff_callbacks[#deferred_diff_callbacks + 1] = function() callback(result) end
    end)
  end
  return original_system(command, opts, callback)
end
view.emitter.files_updated()
local rename_map_pending = vim.wait(5000, function() return #deferred_diff_callbacks > 0 end, 10)
local refreshing_session = highlights._test.session(view)
check(rename_map_pending, "Diffview refresh should reach the deferred rename-map result")
check(
  refreshing_session and refreshing_session.base == nil,
  "refresh should not publish a base snapshot before its rename map is ready"
)
local shown_while_refreshing, hidden_while_refreshing = highlights.toggle_all(review_buf)
check(
  shown_while_refreshing and not hidden_while_refreshing,
  "review highlights should be showable while refresh metadata is pending"
)
check(#early_blob_reads == 0, "showing during refresh should not read blobs before the rename map is ready")
local hidden_again, hidden_after_toggle = highlights.toggle_all(review_buf)
check(hidden_again and hidden_after_toggle, "review highlights should remain hideable during a pending refresh")
vim.system = original_system
for _, resume in ipairs(deferred_diff_callbacks) do
  resume()
end
check(
  vim.wait(5000, function()
    local active = highlights._test.session(view)
    return active
      and active.base
      and active.oldpaths["rename-new.txt"] == "rename-old.txt"
      and #marks(review_buf, active.namespace) == 0
      and #marks(rename_buf, active.namespace) == 0
      and #marks(untracked_buf, active.namespace) == 0
  end, 10),
  "all review buffers should stay hidden after edits and Diffview refreshes"
)

local shown, visible = highlights.toggle_all(review_buf)
check(shown and not visible, "review highlight toggle should show the active review session")
local all_restored = vim.wait(
  3000,
  function()
    return has_group(review_buf, namespace, "DiffChange", 1)
      and has_group(rename_buf, namespace, "DiffChange", 1)
      and has_group(untracked_buf, namespace, "DiffAdd", 0)
  end,
  10
)
check(
  all_restored,
  ("showing a review should render every loaded source buffer again (marks: %d/%d/%d)"):format(
    #marks(review_buf, namespace),
    #marks(rename_buf, namespace),
    #marks(untracked_buf, namespace)
  )
)

vim.api.nvim_buf_set_lines(review_buf, 0, 1, false, { "same changed" })
vim.api.nvim_exec_autocmds("TextChanged", { buf = review_buf })
check(
  vim.wait(3000, function() return has_group(review_buf, namespace, "DiffChange", 0) end, 10),
  "buffer edits should refresh review highlights"
)
vim.bo[review_buf].modified = false

check(type(view.emitter.files_updated) == "function", "the session should listen for Diffview file updates")
view.emitter.files_updated()
check(
  vim.wait(5000, function()
    local active = highlights._test.session(view)
    return active and active.base and #marks(review_buf, active.namespace) > 0
  end, 10),
  "Diffview file updates should rebuild review highlights"
)

require("plugins.diffview")
local config = require("diffview.config").get_config()
config.hooks.view_closed(view)
check(highlights._test.session(view) == nil, "Diffview close hook should stop its highlight session")
check(#marks(review_buf, namespace) == 0, "closing Diffview should clear line highlights")
check(#marks(rename_buf, namespace) == 0, "closing Diffview should clear renamed-file highlights")
check(#marks(untracked_buf, namespace) == 0, "closing Diffview should clear untracked-file highlights")

vim.api.nvim_exec_autocmds("BufEnter", { buf = review_buf })
vim.wait(200)
check(#marks(review_buf, namespace) == 0, "closed sessions should not redraw on later buffer events")

local actions = require("plugins.diffview.actions")
local snacks = require("snacks")
local original_picker = snacks.picker
local picker_ready = false
vim.defer_fn(function() picker_ready = true end, 20)
check(vim.wait(1000, function() return picker_ready end, 10), "Snacks picker setup should settle before stubbing it")
local original_open_command = actions.open_command
local original_cwd = vim.fn.getcwd()
local activation_view = make_view()
local opened_command
local opened_slot
snacks.picker = function(opts)
  opts.confirm({ close = function() end }, { branch = "main" })
end
actions.open_command = function(command, opts)
  opened_command = command
  opened_slot = opts and opts.slot
  return activation_view
end
vim.api.nvim_set_current_buf(review_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
actions.open_line_history()
check(opened_command == "2,2DiffviewFileHistory", "<leader>gl should open full history for the current line")
check(opened_slot == "line-history", "<leader>gl should own an independent Diffview slot")
check(
  type(activation_view.emitter.file_open_post) == "function",
  "<leader>gl should follow the traced patch hunk in Diffview"
)
check(
  actions._line_history_changed_row({ old_row = 20, old_content = { { 3, { "changed" } } } }, "old") == 22,
  "line-history focus should account for context before the first changed old line"
)
check(
  actions._line_history_changed_row({ new_row = 0, new_content = {} }, "new") == 1,
  "line-history focus should clamp empty-side hunk positions to a valid line"
)
check(
  actions._line_history_find_anchor_row(
    { "first changed line", "context", "  const reservedMaterials: IItemRequested[] = [];", "tail" },
    { [-1] = "context", [0] = "const reservedMaterials: IItemRequested[] = [];", [1] = "tail" },
    1
  ) == 3,
  "line-history focus should prefer the traced source line over the first changed line of a large hunk"
)
actions.open_file_history()
check(
  opened_command == "DiffviewFileHistory --first-parent %",
  "<leader>gL should open first-parent history for the current file"
)
check(opened_slot == "file-history", "<leader>gL should own an independent Diffview slot")
actions.open_project_history()
check(
  opened_command == "DiffviewFileHistory --first-parent",
  "<leader>gh should open first-parent history for the project"
)
check(opened_slot == "project-history", "<leader>gh should own an independent Diffview slot")
opened_command = nil
vim.cmd.lcd(repo)
actions.open_branch_diff()
check(
  vim.wait(3000, function() return opened_command ~= nil end, 10),
  "<leader>gov action should resolve the repository context asynchronously"
)
vim.cmd.lcd(original_cwd)
actions.open_command = original_open_command
snacks.picker = original_picker
check(opened_command == "DiffviewOpen main...", "<leader>gov action should preserve the three-dot comparison")
check(opened_slot == "branch-diff", "<leader>gov should own an independent Diffview slot")
check(
  highlights._test.session(activation_view) ~= nil,
  "<leader>gov action should start highlights for its Diffview view"
)
check(highlights.stop(activation_view), "the action-wired highlight session should be stoppable")

local line_view = make_view()
opened_command = nil
actions.open_command = function(command, opts)
  opened_command = command
  opened_slot = opts and opts.slot
  return line_view
end
vim.cmd.lcd(repo)
vim.api.nvim_set_current_buf(review_buf)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
actions.open_line_feature_diff()
check(
  vim.wait(3000, function() return opened_command ~= nil end, 10),
  "<leader>gm action should resolve the repository and line asynchronously"
)
vim.cmd.lcd(original_cwd)
actions.open_command = original_open_command
local line_session = highlights._test.session(line_view)
check(
  opened_command == "DiffviewOpen " .. feature_commit .. "^!",
  "<leader>gm action should preserve the single-commit comparison"
)
check(opened_slot == "line-feature", "<leader>gm should own an independent Diffview slot")
check(
  line_session and line_session.base_ref == feature_commit .. "^" and line_session.base_mode == "revision",
  "<leader>gm should highlight from the selected commit's exact parent"
)
local feature_parent = run({ "rev-parse", feature_commit .. "^" }, repo)
check(
  vim.wait(3000, function()
    local active = highlights._test.session(line_view)
    return active and active.base == feature_parent
  end, 10),
  "<leader>gm should resolve the exact first-parent commit"
)
local line_toggled, line_hidden = highlights.toggle_all(review_buf)
check(line_toggled and line_hidden, "the session-wide highlight toggle should also work for <leader>gm")
check(
  #marks(review_buf, line_session.namespace) == 0,
  "<leader>gm review highlights should be hideable without closing Diffview"
)
check(#marks(rename_buf, line_session.namespace) == 0, "<leader>gm should hide highlights in every loaded file")
local line_shown, line_visible = highlights.toggle_all(review_buf)
check(line_shown and not line_visible, "the <leader>gm review highlights should be showable again")
check(
  vim.wait(3000, function() return has_group(review_buf, line_session.namespace, "DiffChange", 1) end, 10),
  "<leader>gm source highlights should render again after toggling on"
)
check(highlights.stop(line_view), "the <leader>gm highlight session should be stoppable")

local stale_view = make_view()
check(highlights.start(stale_view, { root = repo, base = "main" }), "a replacement session should start")
local stale_namespace = highlights._test.session(stale_view).namespace
check(highlights.stop(stale_view), "an active replacement session should stop")
vim.wait(500)
check(#marks(review_buf, stale_namespace) == 0, "late Git callbacks must not redraw a stopped session")

local parsed = highlights._test.parse_rename_map("R100\0old name\0new name\0M\0plain\0")
check(parsed["new name"] == "old name", "NUL-delimited rename metadata should preserve old paths")

if #failures > 0 then
  io.stderr:write(
    ("Diffview review highlight test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Diffview review highlight test passed: %d assertions"):format(assertions))
