local worktrees = require("core.git.worktrees")
local worktree_statusline = require("plugins.lualine.worktree")
local branch_picker = require("plugins.snacks.git")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function run(command, cwd)
  local result = vim.system(command, { cwd = cwd, text = true }):wait()
  if result.code ~= 0 then
    error(vim.trim(result.stderr or result.stdout or "command failed"), 2)
  end
  return result
end

local parsed = worktrees.parse_porcelain(table.concat({
  "worktree /repo",
  "HEAD 1111111111111111111111111111111111111111",
  "branch refs/heads/main",
  "",
  "worktree /repo/.worktrees/topic",
  "HEAD 2222222222222222222222222222222222222222",
  "detached",
  "locked maintenance",
  "prunable gitdir file points to non-existent location",
  "",
}, "\0"))
check(#parsed == 2, "porcelain parser should return both worktrees")
check(parsed[1].branch == "main", "porcelain parser should shorten local branch refs")
check(parsed[2].detached, "porcelain parser should preserve detached state")
check(parsed[2].locked == "maintenance", "porcelain parser should preserve locked reason")
check(
  parsed[2].prunable == "gitdir file points to non-existent location",
  "porcelain parser should preserve prunable reason"
)
local parsed_status = worktrees.parse_status(table.concat({
  "# branch.oid 1111111111111111111111111111111111111111",
  "# branch.head feature/status",
  "# branch.upstream origin/feature/status",
  "# branch.ab +2 -3",
  "1 .M N... 100644 100644 100644 1111111 1111111 changed.lua",
}, "\n"))
check(parsed_status.dirty, "status parser should detect tracked changes")
check(parsed_status.ahead == 2 and parsed_status.behind == 3, "status parser should preserve divergence")
check(parsed_status.upstream == "origin/feature/status", "status parser should preserve upstream")
local previous_restore_request = vim.env.NVIM_WORKTREE_SESSION_RESTORE
vim.env.NVIM_WORKTREE_SESSION_RESTORE = "/repo"
check(worktrees.consume_session_restore_request("/repo"), "matching worktree session request should be consumed")
check(vim.env.NVIM_WORKTREE_SESSION_RESTORE == nil, "session request should be one-shot")
vim.env.NVIM_WORKTREE_SESSION_RESTORE = "/repo"
check(not worktrees.consume_session_restore_request("/other"), "session request must match the target cwd")
check(vim.env.NVIM_WORKTREE_SESSION_RESTORE == nil, "mismatched session request should still be cleared")
vim.env.NVIM_WORKTREE_SESSION_RESTORE = previous_restore_request
check(
  worktree_statusline.format("/repo", "/repo/.git", "main") == "",
  "primary checkout should not spend statusline space on a redundant badge"
)
check(
  worktree_statusline.format("/repo/.worktrees/feature/picker", "/repo/.git", "feature/picker")
    == "picker",
  "linked checkout should show its directory name in lualine"
)
check(
  worktree_statusline.format("/repo/.worktrees/review", "/repo/.git", "HEAD") == "review",
  "detached worktree should retain its directory name in lualine"
)
local long_branch = "gibb/vnd-5998/add-daily-ai-cleanliness-score-query"
local compact_branch = worktree_statusline.compact_branch(long_branch)
check(vim.fn.strdisplaywidth(compact_branch) <= 36, "long branch names should have a bounded display width")
check(compact_branch:find("…", 1, true) ~= nil, "compacted branch names should make truncation explicit")
check(
  worktree_statusline.compact_branch("main") == "main",
  "short branch names should remain unchanged"
)

local lualine_config = require("lualine").get_config()
check(lualine_config.options.icons_enabled, "minimal lualine should retain semantic icons")
check(
  lualine_config.options.component_separators.left == "" and lualine_config.options.component_separators.right == "",
  "minimal lualine should not draw pipe separators"
)
local rendered_statusline = require("lualine").statusline(true)
check(type(rendered_statusline) == "string", "configured lualine should render without formatter errors")

local original_cwd = vim.fn.getcwd()
local temp_root = vim.fn.tempname()
local remote_root = temp_root .. "-remote.git"
vim.fn.mkdir(vim.fs.joinpath(temp_root, ".config", "nvim"), "p")
temp_root = vim.uv.fs_realpath(temp_root)

local ok, err = xpcall(function()
  run({ "git", "init", "-q", "-b", "main" }, temp_root)
  run({ "git", "config", "user.email", "worktrees@example.invalid" }, temp_root)
  run({ "git", "config", "user.name", "Worktree Test" }, temp_root)
  run({ "git", "config", "commit.gpgsign", "false" }, temp_root)

  local source_file = vim.fs.joinpath(temp_root, ".config", "nvim", "init.lua")
  vim.fn.writefile({ "return true" }, source_file)
  run({ "git", "add", "." }, temp_root)
  run({ "git", "commit", "-q", "-m", "initial" }, temp_root)
  run({ "git", "switch", "-q", "-c", "base/topic" }, temp_root)
  vim.fn.writefile({ "return 'base-topic'" }, source_file)
  run({ "git", "add", "." }, temp_root)
  run({ "git", "commit", "-q", "-m", "base topic" }, temp_root)
  local base_head = vim.trim(run({ "git", "rev-parse", "HEAD" }, temp_root).stdout)
  run({ "git", "switch", "-q", "main" }, temp_root)

  local workspace = vim.fs.joinpath(temp_root, ".config", "nvim")
  vim.cmd.cd(vim.fn.fnameescape(workspace))
  local context, context_error = worktrees.context()
  check(context ~= nil, "worktree context failed: " .. tostring(context_error))
  check(context.primary == vim.uv.fs_realpath(temp_root), "primary worktree should be the original checkout")
  check(context.root == context.primary, "current root should initially be the primary worktree")
  check(context.relative_cwd == vim.fs.joinpath(".config", "nvim"), "context should preserve subproject cwd")
  check(context.worktrees[1].primary and context.worktrees[1].current, "primary/current flags should be set")
  check(worktrees.display_name(context.worktrees[1]) == "primary", "primary worktree should keep its stable display name")
  local suggested_name = worktrees.suggest_name(context)
  check(suggested_name:match("^%a+%d%d$") ~= nil, "suggested worktree names should be short and branch-independent")
  local invalid_name, invalid_name_error = worktrees.validate_name("../outside")
  check(not invalid_name, "worktree names must not escape the managed directory")
  check(invalid_name_error:find("may only contain", 1, true) ~= nil, "invalid worktree names should be actionable")

  local missing, missing_error = worktrees.add("feature/missing", context, { mode = "existing" })
  check(not missing, "existing mode must not create a missing branch")
  check(missing_error == "branch does not exist: feature/missing", "missing existing branch should be actionable")

  run({ "git", "branch", "feature/picker" }, temp_root)
  local created, create_error, was_created =
    worktrees.add("feature/picker", context, { mode = "existing", name = "picker01" })
  check(created ~= nil, "worktree creation failed: " .. tostring(create_error))
  check(was_created == true, "existing branch should report a newly created worktree")
  check(created.branch == "feature/picker", "created worktree should retain its branch")
  check(
    created.path == vim.fs.joinpath(temp_root, ".worktrees", "picker01"),
    "custom worktree name should be independent from its branch"
  )
  check(worktrees.display_name(created) == "picker01", "linked worktree display name should come from its directory")

  run({ "git", "branch", "feature/other" }, temp_root)
  local collision, collision_error =
    worktrees.add("feature/other", context, { mode = "existing", name = "picker01" })
  check(not collision, "duplicate worktree directory names must be rejected")
  check(collision_error == "worktree name already exists: picker01", "name collisions should be actionable")

  local based, based_error = worktrees.add("feature/from-base", context, {
    mode = "new",
    name = "base01",
    base = "base/topic",
  })
  check(based ~= nil, "new worktree from selected base failed: " .. tostring(based_error))
  check(
    vim.trim(run({ "git", "rev-parse", "HEAD" }, based.path).stdout) == base_head,
    "new branch should start at the selected base revision"
  )
  local removed_based, removed_based_error = worktrees.remove(based, context)
  check(removed_based, "selected-base worktree cleanup failed: " .. tostring(removed_based_error))
  local invalid_base, invalid_base_error = worktrees.add("feature/invalid-base", context, {
    mode = "new",
    name = "invalid01",
    base = "refs/heads/does-not-exist",
  })
  check(not invalid_base, "new worktree creation must reject a missing base")
  check(
    invalid_base_error == "base revision does not exist: refs/heads/does-not-exist",
    "missing base error should be actionable"
  )

  local child_workspace = worktrees.workspace_path(created, context)
  check(
    child_workspace == vim.fs.joinpath(created.path, ".config", "nvim"),
    "target worktree should preserve the current subproject path"
  )
  vim.cmd.cd(vim.fn.fnameescape(child_workspace))
  check(
    vim.wait(3000, function() return worktree_statusline.status() == "picker01" end, 20),
    "lualine should refresh to the linked worktree name after cwd changes"
  )
  check(
    require("lualine").statusline(true):find("󰉋 picker01", 1, true) ~= nil,
    "linked worktree should render as a distinct folder component"
  )
  vim.cmd.cd(vim.fn.fnameescape(workspace))
  check(
    vim.wait(3000, function() return worktree_statusline.status() == "" end, 20),
    "returning to primary should remove the redundant worktree component"
  )

  local exclude = vim.fs.joinpath(temp_root, ".git", "info", "exclude")
  check(vim.tbl_contains(vim.fn.readfile(exclude), ".worktrees/"), "local Git exclude should hide nested worktrees")

  local same, same_error, same_created = worktrees.add("feature/picker", context, { mode = "existing" })
  check(same ~= nil, "existing attached branch lookup failed: " .. tostring(same_error))
  check(same.path == created.path and same_created == false, "existing worktree should be reused")

  local child_file = vim.fs.joinpath(created.path, ".config", "nvim", "init.lua")
  vim.fn.writefile({ "return false" }, child_file)
  local status_context, status_context_error = worktrees.context(workspace)
  check(status_context ~= nil, "status context failed: " .. tostring(status_context_error))
  local statuses_done = false
  local updated = 0
  local cancel_status = worktrees.statuses_async(status_context, function() updated = updated + 1 end, function()
    statuses_done = true
  end)
  check(type(cancel_status) == "function", "status scan should return a cancellation function")
  check(not statuses_done, "status scan must not block while Git runs")
  check(vim.wait(3000, function() return statuses_done end, 20), "status scan should complete")
  check(updated == #status_context.worktrees, "status scan should update every worktree")
  local picker_status
  for _, item in ipairs(status_context.worktrees) do
    if item.branch == "feature/picker" then picker_status = item end
  end
  check(picker_status and picker_status.dirty, "async status should detect a dirty linked worktree")

  local picker_config
  local list_updates = 0
  local fake_picker = {
    closed = false,
    list = {
      update = function() list_updates = list_updates + 1 end,
    },
    refresh = function() end,
  }
  local original_picker = Snacks.picker
  Snacks.picker = function(config)
    picker_config = config
    return fake_picker
  end
  local picker_opened, opened_picker = pcall(branch_picker.open)
  Snacks.picker = original_picker
  check(picker_opened, "Git branch picker should open: " .. tostring(opened_picker))
  check(opened_picker == fake_picker and picker_config ~= nil, "Git branch picker should return its picker")
  check(
    picker_config.win.input.keys["<M-r>"][1] == "git_branches_refresh",
    "Git branch picker should expose async branch/status refresh"
  )
  local function formatted_text(item)
    local chunks = picker_config.format(item)
    return table.concat(vim.tbl_map(function(chunk) return chunk[1] end, chunks))
  end
  local dirty_text = formatted_text({
    branch = "main",
    current = true,
    is_remote = false,
    ahead = 2,
    behind = 1,
    worktree = { primary = true, status_loading = false, dirty = true },
  })
  check(
    dirty_text:find("↑2", 1, true)
      and dirty_text:find("↓1", 1, true)
      and dirty_text:find("[primary]", 1, true)
      and dirty_text:find("[dirty]", 1, true),
    "attached branches should show divergence, worktree kind, and dirty state"
  )
  local clean_text = formatted_text({
    branch = "feature/clean",
    current = false,
    is_remote = false,
    worktree = { primary = false, status_loading = false, dirty = false },
  })
  check(
    clean_text:find("[WT]", 1, true) and clean_text:find("[clean]", 1, true),
    "clean linked worktrees should show an explicit clean state"
  )
  local unattached_text = formatted_text({
    branch = "feature/unattached",
    current = false,
    is_remote = false,
  })
  check(
    not unattached_text:find("[clean]", 1, true) and not unattached_text:find("[dirty]", 1, true),
    "unattached branches must not claim a worktree state"
  )
  picker_config.on_close(fake_picker)
  check(list_updates > 0, "Git branch picker status should render asynchronously")

  local removed_dirty, dirty_error = worktrees.remove(created, context)
  check(not removed_dirty, "dirty worktree removal must be refused")
  check(dirty_error == "worktree has uncommitted changes", "dirty removal should return an actionable error")

  vim.fn.writefile({ "return true" }, child_file)
  local removed, remove_error = worktrees.remove(created, context)
  check(removed, "clean worktree removal failed: " .. tostring(remove_error))
  check(vim.fn.isdirectory(created.path) == 0, "removed worktree directory should no longer exist")

  local duplicate, duplicate_error = worktrees.add("feature/picker", context, { mode = "new" })
  check(not duplicate, "new mode must not reuse an existing branch")
  check(duplicate_error == "branch already exists: feature/picker", "duplicate new branch should be actionable")

  local new_worktree = nil
  local new_error = nil
  local new_created = nil
  local create_finished = false
  local create_stages = {}
  local creation_started = worktrees.add_async("feature/new", context, {
    mode = "new",
    base = "base/topic",
    on_progress = function(stage) create_stages[#create_stages + 1] = stage end,
  }, function(created_worktree, create_error, was_created)
    new_worktree = created_worktree
    new_error = create_error
    new_created = was_created
    create_finished = true
  end)
  check(creation_started, "new worktree creation should start asynchronously")
  check(not create_finished, "async worktree creation must not block until Git exits")
  check(
    vim.wait(3000, function() return create_finished end, 20),
    "async worktree creation should eventually invoke its callback"
  )
  check(new_worktree ~= nil, "explicit async branch creation failed: " .. tostring(new_error))
  check(new_created == true and new_worktree.branch == "feature/new", "new mode should create branch and worktree")
  check(
    vim.trim(run({ "git", "rev-parse", "HEAD" }, new_worktree.path).stdout) == base_head,
    "async branch creation should honor the selected base revision"
  )
  check(
    vim.fs.basename(new_worktree.path):match("^%a+%d%d$") ~= nil,
    "core worktree creation should auto-name the directory when no name is supplied"
  )
  check(
    vim.deep_equal(create_stages, { "refresh", "validate", "create", "finalize" }),
    "async creation should report each lifecycle stage"
  )
  local async_removed = nil
  local async_remove_error = nil
  local removal_stages = {}
  local removal_started = worktrees.remove_async(new_worktree, context, function(removed, removal_error)
    async_removed = removed
    async_remove_error = removal_error
  end, function(stage)
    removal_stages[#removal_stages + 1] = stage
  end)
  check(removal_started, "clean worktree removal should start asynchronously")
  check(async_removed == nil, "async worktree removal must not block until Git exits")
  check(
    vim.wait(3000, function() return async_removed ~= nil end, 20),
    "async worktree removal should eventually invoke its callback"
  )
  check(async_removed, "async worktree cleanup failed: " .. tostring(async_remove_error))
  check(vim.fn.isdirectory(new_worktree.path) == 0, "async removal should delete the worktree directory")
  check(
    vim.deep_equal(removal_stages, { "check", "remove" }),
    "async removal should report dirty-check and deletion stages"
  )

  run({ "git", "init", "--bare", "-q", remote_root })
  run({ "git", "remote", "add", "origin", remote_root }, temp_root)
  run({ "git", "push", "-q", "-u", "origin", "main" }, temp_root)
  run({ "git", "branch", "remote-only", "main" }, temp_root)
  run({ "git", "push", "-q", "origin", "remote-only" }, temp_root)
  run({ "git", "branch", "-D", "remote-only" }, temp_root)
  run({ "git", "update-ref", "-d", "refs/remotes/origin/remote-only" }, temp_root)
  local fetch_done, fetch_ok, fetch_error = false, false, nil
  worktrees.fetch_async(context, function(fetched, fetch_err)
    fetch_ok, fetch_error, fetch_done = fetched, fetch_err, true
  end)
  check(not fetch_done, "fetch must not block while Git contacts remotes")
  check(vim.wait(3000, function() return fetch_done end, 20), "fetch should complete")
  check(fetch_ok, "fetch failed: " .. tostring(fetch_error))
  run({ "git", "show-ref", "--verify", "refs/remotes/origin/remote-only" }, temp_root)

  run({ "git", "branch", "feature/prunable", "main" }, temp_root)
  local prunable, prunable_error = worktrees.add("feature/prunable", context, {
    mode = "existing",
    name = "prune01",
  })
  check(prunable ~= nil, "prunable worktree setup failed: " .. tostring(prunable_error))
  check(vim.fn.delete(prunable.path, "rf") == 0, "test should remove the linked checkout directory")
  run({ "git", "config", "gc.worktreePruneExpire", "now" }, temp_root)
  local prune_context, prune_context_error = worktrees.context(workspace)
  check(prune_context ~= nil, "prune context failed: " .. tostring(prune_context_error))
  local preview_done, preview_lines, preview_error = false, nil, nil
  worktrees.prune_preview_async(prune_context, function(lines, preview_err)
    preview_lines, preview_error, preview_done = lines, preview_err, true
  end)
  check(not preview_done, "prune dry-run must not block")
  check(vim.wait(3000, function() return preview_done end, 20), "prune dry-run should complete")
  check(preview_lines and #preview_lines > 0, "prune dry-run failed: " .. tostring(preview_error))
  check(
    table.concat(preview_lines, "\n"):find("prune01", 1, true) ~= nil,
    "prune preview should identify the expired worktree metadata"
  )
  local prune_done, prune_ok, prune_result = false, false, nil
  worktrees.prune_async(prune_context, function(pruned, result)
    prune_ok, prune_result, prune_done = pruned, result, true
  end)
  check(not prune_done, "worktree prune must not block")
  check(vim.wait(3000, function() return prune_done end, 20), "worktree prune should complete")
  check(prune_ok, "worktree prune failed: " .. tostring(prune_result))
  check(
    vim.fn.isdirectory(vim.fs.joinpath(temp_root, ".git", "worktrees", "prune01")) == 0,
    "prune should remove expired administrative metadata"
  )
  run({ "git", "show-ref", "--verify", "refs/heads/feature/prunable" }, temp_root)

  check(worktrees.restart_available(), "Neovim 0.12 native :restart should be available")
end, debug.traceback)

vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
vim.fn.delete(remote_root, "rf")
if not ok then error(err) end

print(("Worktree tests passed: %d assertions"):format(assertions))
