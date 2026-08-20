local worktrees = require("core.git.worktrees")
local git_branches = require("core.git.branches")
local worktree_statusline = require("plugins.lualine.worktree")
local branch_picker = require("plugins.snacks.git")
local worktree_picker = require("plugins.snacks.worktrees")
local git_help = require("plugins.snacks.git_help")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local help_lines, help_key_width = git_help.format({
  { key = "<CR>", desc = "Select" },
  { key = "?", desc = "Close help" },
})
check(help_key_width == 4, "contextual Git help should align its key column")
check(#help_lines == 2 and help_lines[1]:find("Select", 1, true), "contextual Git help should format actions")
local help_owner = {}
local help_win = git_help.toggle(help_owner, "Test Keymaps", {
  { key = "<CR>", desc = "Select" },
  { key = "?", desc = "Close help" },
})
check(help_win and vim.api.nvim_win_is_valid(help_win), "contextual Git help should open a floating window")
check(git_help.toggle(help_owner, "Test Keymaps", {}) == nil, "contextual Git help should toggle closed")
check(not vim.api.nvim_win_is_valid(help_win), "contextual Git help should close its floating window")

local function run(command, cwd)
  local result = vim.system(command, { cwd = cwd, text = true }):wait()
  if result.code ~= 0 then error(vim.trim(result.stderr or result.stdout or "command failed"), 2) end
  return result
end

local parsed = worktrees.parse_porcelain(table.concat({
  "worktree /repo",
  "HEAD 1111111111111111111111111111111111111111",
  "branch refs/heads/main",
  "",
  "worktree /repo-topic",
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
  worktree_statusline.format("/repo-picker", "/repo/.git", "feature/picker") == "picker",
  "linked checkout should show its directory name in lualine"
)
check(
  worktree_statusline.format("/repo-review", "/repo/.git", "HEAD") == "review",
  "detached worktree should retain its directory name in lualine"
)
local long_branch = "gibb/vnd-5998/add-daily-ai-cleanliness-score-query"
check(
  worktree_statusline.compact_branch(long_branch) == long_branch,
  "lualine branch helper should preserve full branch name"
)
check(worktree_statusline.compact_branch("main") == "main", "short branch names should remain unchanged")
check(
  require("core.git.display").compact("feature/ปรับปรุง/very-long-branch-name", 20):find("…", 1, true)
    ~= nil,
  "shared Git labels should compact display-width-aware names"
)

local lualine_config = require("lualine").get_config()
check(lualine_config.options.icons_enabled, "minimal lualine should retain semantic icons")
check(
  lualine_config.options.component_separators.left == "" and lualine_config.options.component_separators.right == "",
  "minimal lualine should not draw pipe separators"
)
local worktree_component = vim.iter(lualine_config.sections.lualine_b):find(
  function(component) return type(component) == "table" and component[1] == worktree_statusline.status end
)
local branch_component = vim.iter(lualine_config.sections.lualine_b):find(
  function(component) return type(component) == "table" and component[1] == worktree_statusline.branch end
)
check(
  worktree_component and branch_component and worktree_component.color == branch_component.color,
  "worktree and branch should inherit the same subdued lualine section color"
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
  check(
    vim.wait(3000, function() return worktree_statusline.branch() == "main" end, 20),
    "lualine should resolve the initial branch after entering the repository"
  )

  run({ "git", "switch", "-q", "base/topic" }, temp_root)
  vim.api.nvim_exec_autocmds("FocusGained", {})
  check(
    vim.wait(3000, function() return worktree_statusline.branch() == "base/topic" end, 20),
    "lualine should refresh an externally changed branch when focus returns"
  )
  run({ "git", "switch", "-q", "main" }, temp_root)
  vim.api.nvim_exec_autocmds("FocusGained", {})
  check(
    vim.wait(3000, function() return worktree_statusline.branch() == "main" end, 20),
    "lualine should restore the externally changed branch without a buffer or tab switch"
  )

  local lualine_worktree_events = {}
  for _, autocmd in ipairs(vim.api.nvim_get_autocmds({ group = "LualineWorktree" })) do
    lualine_worktree_events[autocmd.event] = true
  end
  check(lualine_worktree_events.ShellCmdPost, "lualine should refresh after shell commands")
  check(lualine_worktree_events.TermClose, "lualine should refresh after embedded terminals close")

  local context, context_error = worktrees.context()
  check(context ~= nil, "worktree context failed: " .. tostring(context_error))
  check(context.primary == vim.uv.fs_realpath(temp_root), "primary worktree should be the original checkout")
  check(context.root == context.primary, "current root should initially be the primary worktree")
  check(context.relative_cwd == vim.fs.joinpath(".config", "nvim"), "context should preserve subproject cwd")
  check(context.worktrees[1].primary and context.worktrees[1].current, "primary/current flags should be set")
  check(
    worktrees.display_name(context.worktrees[1]) == "primary",
    "primary worktree should keep its stable display name"
  )

  do
    local original_system = vim.system
    local pending_context = {}
    local function fake_context_system(command, opts, callback)
      local process = { command = command, opts = opts, killed = false, signal = nil }
      function process:kill(signal)
        self.killed = true
        self.signal = signal
      end
      pending_context[#pending_context + 1] = { process = process, callback = callback }
      return process
    end
    vim.system = fake_context_system
    local async_context, async_context_error, async_context_calls
    local async_cancel = worktrees.context_async(vim.fs.joinpath(temp_root, ".config", "nvim"), function(value, err)
      async_context, async_context_error, async_context_calls = value, err, (async_context_calls or 0) + 1
    end)
    check(#pending_context == 1, "worktree context should start with root discovery")
    check(
      pending_context[1].process.opts.cwd == vim.fs.joinpath(temp_root, ".config", "nvim"),
      "worktree root discovery should use the captured cwd"
    )
    pending_context[1].callback({ code = 0, stdout = temp_root .. "\n", stderr = "" })
    check(
      vim.wait(1000, function() return #pending_context == 2 end, 10),
      "worktree context should discover common metadata next"
    )
    check(
      pending_context[2].process.opts.cwd == temp_root,
      "worktree common metadata should run from the discovered root"
    )
    pending_context[2].callback({ code = 0, stdout = temp_root .. "/.git\n", stderr = "" })
    check(
      vim.wait(1000, function() return #pending_context == 3 end, 10),
      "worktree context should list worktrees last"
    )
    check(pending_context[3].process.opts.cwd == temp_root, "worktree listing should run from the discovered root")
    pending_context[3].callback({
      code = 0,
      stdout = table.concat({ "worktree " .. temp_root, "HEAD deadbeef", "branch refs/heads/main", "" }, "\0"),
      stderr = "",
    })
    check(vim.wait(1000, function() return async_context_calls == 1 end, 10), "worktree context should callback once")
    check(async_context and async_context.root == temp_root, "async worktree context should preserve its root")
    check(async_context_error == nil, "successful async worktree context should not report an error")
    pending_context[3].callback({ code = 0, stdout = "late\n", stderr = "" })
    vim.wait(100)
    check(async_context_calls == 1, "late context completion should not invoke the callback twice")
    pending_context = {}
    local cancelled_context_calls
    local cancelled_context_cancel = worktrees.context_async(temp_root, function() cancelled_context_calls = true end)
    check(#pending_context == 1, "cancel test should start root discovery")
    cancelled_context_cancel()
    check(
      pending_context[1].process.killed and pending_context[1].process.signal == 15,
      "context cancellation should kill Git"
    )
    pending_context[1].callback({ code = 0, stdout = temp_root .. "\n", stderr = "" })
    vim.wait(100)
    check(not cancelled_context_calls, "cancelled context should suppress late callbacks")
    vim.system = original_system
  end

  local branch_create_done, branch_created, branch_create_error = false, false, nil
  local branch_create_started = git_branches.create_async(
    "feature/managed",
    {
      branch = "base/topic",
      is_remote = false,
    },
    temp_root,
    function(created_ok, create_err)
      branch_created, branch_create_error, branch_create_done = created_ok, create_err, true
    end
  )
  check(branch_create_started, "managed branch creation should start asynchronously")
  check(not branch_create_done, "managed branch creation must not block")
  check(vim.wait(3000, function() return branch_create_done end, 20), "managed branch creation should complete")
  check(branch_created, "managed branch creation failed: " .. tostring(branch_create_error))
  check(
    vim.trim(run({ "git", "branch", "--show-current" }, temp_root).stdout) == "feature/managed",
    "managed branch creation should check out the new branch"
  )
  check(
    vim.trim(run({ "git", "rev-parse", "HEAD" }, temp_root).stdout) == base_head,
    "managed branch should start from the selected base"
  )
  run({ "git", "switch", "-q", "main" }, temp_root)

  local rename_done, renamed, rename_error = false, false, nil
  git_branches.rename_async(
    {
      branch = "feature/managed",
      is_remote = false,
      current = false,
    },
    "feature/managed-renamed",
    temp_root,
    function(rename_ok, rename_err)
      renamed, rename_error, rename_done = rename_ok, rename_err, true
    end
  )
  check(not rename_done, "branch rename must not block")
  check(vim.wait(3000, function() return rename_done end, 20), "branch rename should complete")
  check(renamed, "branch rename failed: " .. tostring(rename_error))
  run({ "git", "show-ref", "--verify", "refs/heads/feature/managed-renamed" }, temp_root)

  local attached_rename_done, attached_rename_error = false, nil
  local attached_rename_started = git_branches.rename_async(
    {
      branch = "feature/attached",
      is_remote = false,
      current = false,
      worktree = { current = false },
    },
    "feature/attached-renamed",
    temp_root,
    function(_, rename_err)
      attached_rename_error, attached_rename_done = rename_err, true
    end
  )
  check(not attached_rename_started, "rename should reject a branch attached elsewhere before starting Git")
  check(vim.wait(1000, function() return attached_rename_done end, 20), "attached rename rejection should callback")
  check(
    attached_rename_error == "cannot rename a branch attached to another worktree",
    "attached rename rejection should be actionable"
  )

  run({ "git", "branch", "feature/delete-safe", "main" }, temp_root)
  local delete_done, deleted, delete_error = false, false, nil
  git_branches.delete_async(
    {
      branch = "feature/delete-safe",
      is_remote = false,
      current = false,
    },
    temp_root,
    function(delete_ok, delete_err)
      deleted, delete_error, delete_done = delete_ok, delete_err, true
    end
  )
  check(not delete_done, "safe branch deletion must not block")
  check(vim.wait(3000, function() return delete_done end, 20), "safe branch deletion should complete")
  check(deleted, "safe branch deletion failed: " .. tostring(delete_error))
  check(vim
    .system({ "git", "show-ref", "--verify", "refs/heads/feature/delete-safe" }, {
      cwd = temp_root,
      text = true,
    })
    :wait().code ~= 0, "safe branch deletion should remove the local ref")

  local unmerged_delete_done, unmerged_deleted, unmerged_delete_reason = false, nil, nil
  git_branches.delete_async(
    {
      branch = "feature/managed-renamed",
      is_remote = false,
      current = false,
    },
    temp_root,
    function(delete_ok, _, reason)
      unmerged_deleted, unmerged_delete_reason, unmerged_delete_done = delete_ok, reason, true
    end
  )
  check(vim.wait(3000, function() return unmerged_delete_done end, 20), "unmerged deletion should complete")
  check(not unmerged_deleted, "safe deletion must preserve an unmerged branch")
  check(unmerged_delete_reason == "not_merged", "safe deletion should identify the archive fallback case")
  run({ "git", "show-ref", "--verify", "refs/heads/feature/managed-renamed" }, temp_root)

  local attached_archive_done, attached_archive_error = false, nil
  local attached_archive_started = git_branches.archive_and_force_delete_async(
    {
      branch = "feature/managed-renamed",
      is_remote = false,
      current = false,
      worktree = { current = false },
    },
    temp_root,
    function(_, archive_err)
      attached_archive_error, attached_archive_done = archive_err, true
    end
  )
  check(not attached_archive_started, "archived force-delete must reject an attached branch before starting Git")
  check(vim.wait(1000, function() return attached_archive_done end, 20), "attached archive rejection should callback")
  check(
    attached_archive_error == "cannot delete a branch attached to a worktree",
    "archived force-delete should preserve attached worktrees"
  )
  run({ "git", "show-ref", "--verify", "refs/heads/feature/managed-renamed" }, temp_root)

  run({ "git", "switch", "-q", "-c", "feature/archive-delete", "main" }, temp_root)
  vim.fn.writefile({ "return 'archive-only'" }, source_file)
  run({ "git", "add", "." }, temp_root)
  run({ "git", "commit", "-q", "-m", "archive-only commit" }, temp_root)
  local archive_head = vim.trim(run({ "git", "rev-parse", "feature/archive-delete" }, temp_root).stdout)
  run({ "git", "switch", "-q", "main" }, temp_root)
  local unique_done, unique_commits, unique_error = false, nil, nil
  git_branches.unique_commits_async(
    {
      branch = "feature/archive-delete",
      is_remote = false,
      current = false,
    },
    temp_root,
    function(commits, unique_err)
      unique_commits, unique_error, unique_done = commits, unique_err, true
    end
  )
  check(not unique_done, "unique-commit review must not block")
  check(vim.wait(3000, function() return unique_done end, 20), "unique-commit review should complete")
  check(unique_commits and #unique_commits > 0, "archive review failed: " .. tostring(unique_error))

  local archive_done, archived, archive_error, recovery_tag = false, false, nil, nil
  git_branches.archive_and_force_delete_async(
    {
      branch = "feature/archive-delete",
      is_remote = false,
      current = false,
    },
    temp_root,
    function(archive_ok, archive_err, tag)
      archived, archive_error, recovery_tag, archive_done = archive_ok, archive_err, tag, true
    end
  )
  check(not archive_done, "archive-and-force-delete must not block")
  check(vim.wait(3000, function() return archive_done end, 20), "archive-and-force-delete should complete")
  check(archived, "archive-and-force-delete failed: " .. tostring(archive_error))
  check(vim
    .system({ "git", "show-ref", "--verify", "refs/heads/feature/archive-delete" }, {
      cwd = temp_root,
      text = true,
    })
    :wait().code ~= 0, "archive-and-force-delete should remove the local branch")
  check(
    recovery_tag
      and vim.trim(run({ "git", "rev-parse", "refs/tags/" .. recovery_tag }, temp_root).stdout) == archive_head,
    "recovery tag should preserve the deleted branch tip"
  )

  local archives_done, archives, archives_error = false, nil, nil
  git_branches.list_archives_async(temp_root, function(listed, list_err)
    archives, archives_error, archives_done = listed, list_err, true
  end)
  check(not archives_done, "archive listing must not block")
  check(vim.wait(3000, function() return archives_done end, 20), "archive listing should complete")
  check(archives and #archives == 1, "archive listing failed: " .. tostring(archives_error))
  local archive = archives and archives[1]
  check(
    archive and archive.tag == recovery_tag and archive.branch == "feature/archive-delete",
    "archive listing should recover the original branch identity"
  )
  check(archive and archive.commit == archive_head, "archive listing should retain the archived commit")

  local recovery_done, recovered, recovery_error, recovered_branch = false, false, nil, nil
  git_branches.recover_archive_async(
    archive,
    "feature/archive-delete",
    temp_root,
    function(recover_ok, recover_err, branch)
      recovered, recovery_error, recovered_branch, recovery_done = recover_ok, recover_err, branch, true
    end
  )
  check(not recovery_done, "branch recovery must not block")
  check(vim.wait(3000, function() return recovery_done end, 20), "branch recovery should complete")
  check(recovered, "branch recovery failed: " .. tostring(recovery_error))
  check(recovered_branch == "feature/archive-delete", "branch recovery should report the restored local branch")
  check(
    vim.trim(run({ "git", "rev-parse", "refs/heads/feature/archive-delete" }, temp_root).stdout) == archive_head,
    "recovered branch should point to the archived commit"
  )
  check(
    vim.trim(run({ "git", "rev-parse", "refs/tags/" .. recovery_tag }, temp_root).stdout) == archive_head,
    "branch recovery should retain its recovery tag"
  )

  local duplicate_recovery_done, duplicate_recovered, duplicate_recovery_error = false, nil, nil
  git_branches.recover_archive_async(archive, "feature/archive-delete", temp_root, function(recover_ok, recover_err)
    duplicate_recovered, duplicate_recovery_error, duplicate_recovery_done = recover_ok, recover_err, true
  end)
  check(vim.wait(3000, function() return duplicate_recovery_done end, 20), "duplicate recovery should complete")
  check(not duplicate_recovered, "branch recovery must not overwrite an existing local branch")
  check(
    duplicate_recovery_error == "local branch already exists: feature/archive-delete",
    "duplicate recovery should return an actionable error"
  )

  vim.fn.writefile({ "return false" }, source_file)
  local dirty_create_done, dirty_create_error = false, nil
  git_branches.create_async(
    "feature/dirty-create",
    {
      branch = "main",
      is_remote = false,
    },
    temp_root,
    function(_, create_err)
      dirty_create_error, dirty_create_done = create_err, true
    end
  )
  check(vim.wait(3000, function() return dirty_create_done end, 20), "dirty create rejection should complete")
  check(
    dirty_create_error == "current worktree has uncommitted changes",
    "branch creation should recheck dirty state before checkout"
  )
  vim.fn.writefile({ "return true" }, source_file)

  local modified_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(modified_buf, 0, -1, false, { "modified" })
  vim.bo[modified_buf].modified = true
  local modified_create_done, modified_create_error = false, nil
  local modified_create_started = git_branches.create_async(
    "feature/modified-create",
    {
      branch = "main",
      is_remote = false,
    },
    temp_root,
    function(_, create_err)
      modified_create_error, modified_create_done = create_err, true
    end
  )
  check(not modified_create_started, "branch creation should reject modified buffers before starting Git")
  check(vim.wait(1000, function() return modified_create_done end, 20), "modified-buffer rejection should callback")
  check(
    modified_create_error == "save or discard modified buffers before creating and checking out a branch",
    "modified-buffer rejection should be actionable"
  )
  vim.api.nvim_buf_delete(modified_buf, { force = true })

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
    created.path == vim.fs.joinpath(vim.fs.dirname(temp_root), vim.fs.basename(temp_root) .. "-picker01"),
    "custom worktree name should be independent from its branch"
  )
  check(worktrees.display_name(created) == "picker01", "linked worktree display name should come from its directory")

  run({ "git", "branch", "feature/other" }, temp_root)
  local collision, collision_error = worktrees.add("feature/other", context, { mode = "existing", name = "picker01" })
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
    vim.wait(3000, function() return worktree_statusline.branch() == "feature/picker" end, 20),
    "lualine should resolve the linked worktree branch from its tab-local cwd"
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
  check(
    vim.wait(3000, function() return worktree_statusline.branch() == "main" end, 20),
    "returning to primary should restore its branch in lualine"
  )

  -- Worktrees are now located at sibling level outside primary checkout directory

  local same, same_error, same_created = worktrees.add("feature/picker", context, { mode = "existing" })
  check(same ~= nil, "existing attached branch lookup failed: " .. tostring(same_error))
  check(same.path == created.path and same_created == false, "existing worktree should be reused")

  local child_file = vim.fs.joinpath(created.path, ".config", "nvim", "init.lua")
  vim.fn.writefile({ "return false" }, child_file)
  local status_context, status_context_error = worktrees.context(workspace)
  check(status_context ~= nil, "status context failed: " .. tostring(status_context_error))
  local statuses_done = false
  local updated = 0
  local cancel_status = worktrees.statuses_async(
    status_context,
    function() updated = updated + 1 end,
    function() statuses_done = true end
  )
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
      win = { win = vim.api.nvim_get_current_win() },
      update = function() list_updates = list_updates + 1 end,
    },
    refresh = function() end,
  }
  local original_picker = Snacks.picker
  local original_branch_fetch = worktrees.fetch_async
  local original_context_async = worktrees.context_async
  local picker_fetch_called = false
  local picker_fetch_callback
  local branch_context_async_called = false
  worktrees.fetch_async = function(_, callback)
    picker_fetch_called = true
    picker_fetch_callback = callback
    return {}
  end
  worktrees.context_async = function(cwd, callback)
    branch_context_async_called = true
    callback(worktrees.context(cwd))
    return function() end
  end
  Snacks.picker = function(config)
    picker_config = config
    return fake_picker
  end
  local picker_opened, opened_picker = pcall(branch_picker.open)
  Snacks.picker = original_picker
  check(picker_opened, "Git branch picker should open: " .. tostring(opened_picker))
  check(opened_picker == fake_picker and picker_config ~= nil, "Git branch picker should return its picker")
  check(branch_context_async_called, "Git branch picker should discover worktrees asynchronously")
  check(not picker_fetch_called, "Git branch picker should open from local refs without fetching")
  local original_branch_list_async = git_branches.list_async
  local branch_list_callback
  local branch_list_cancelled
  git_branches.list_async = function(_, callback)
    branch_list_callback = callback
    branch_list_cancelled = false
    return function() branch_list_cancelled = true end
  end
  local picker_async = require("snacks.picker.util.async")
  local finder_context = {
    picker = fake_picker,
    filter = { filter = function(_, items) return items end },
    git_root = function() return temp_root end,
  }
  local finder = picker_config.finder(picker_config, finder_context)
  local finder_items = {}
  local finder_task = picker_async.new(function()
    finder_context.async = picker_async.running()
    finder(function(item) finder_items[#finder_items + 1] = item end)
  end)
  check(
    vim.wait(1000, function() return branch_list_callback ~= nil end, 10),
    "Git branch picker finder should start branch discovery asynchronously"
  )
  check(#finder_items == 0, "Git branch picker finder should not block or yield items before Git completes")
  branch_list_callback({ { branch = "main", text = "main", commit = "main", is_remote = false } })
  check(
    vim.wait(1000, function() return #finder_items == 1 end, 10),
    "Git branch picker finder should resume after asynchronous discovery"
  )
  check(not finder_task:running(), "Git branch picker finder task should finish after yielding its items")
  check(finder_items[1].branch == "main", "Git branch picker finder should preserve discovered branches")

  branch_list_callback = nil
  local aborted_items = {}
  local aborted_finder = picker_config.finder(picker_config, finder_context)
  local aborted_task = picker_async.new(function()
    finder_context.async = picker_async.running()
    aborted_finder(function(item) aborted_items[#aborted_items + 1] = item end)
  end)
  check(
    vim.wait(1000, function() return branch_list_callback ~= nil end, 10),
    "Git branch picker abort case should start branch discovery"
  )
  aborted_task:abort()
  check(vim.wait(1000, function() return branch_list_cancelled end, 10), "picker abort should cancel branch discovery")
  branch_list_callback({ { branch = "late", text = "late", commit = "late", is_remote = false } })
  vim.wait(100)
  check(#aborted_items == 0, "aborted branch discovery should suppress late finder items")
  git_branches.list_async = original_branch_list_async
  check(picker_config.title == "Git Branches  [?] keymaps", "Git branch picker should keep its title compact")
  check(
    picker_config.win.input.keys["?"][1] == "git_branch_keymaps"
      and vim.tbl_contains(picker_config.win.input.keys["?"].mode, "i"),
    "Git branch picker should open contextual keymap help directly from input mode"
  )
  check(picker_config.actions.git_branch_keymaps ~= nil, "Git branch picker should define contextual help")
  check(
    picker_config.win.input.keys["<C-r>"][1] == "git_branches_refresh",
    "Git branch picker should expose async branch/status refresh"
  )
  local original_checkout_async = git_branches.checkout_async
  local original_statusline_refresh = worktree_statusline.refresh
  local statusline_refreshes = 0
  git_branches.checkout_async = function(_, _, callback)
    callback(true, nil, "feature/statusline-refresh")
    return false
  end
  worktree_statusline.refresh = function() statusline_refreshes = statusline_refreshes + 1 end
  picker_config.confirm(fake_picker, {
    branch = "feature/statusline-refresh",
    is_remote = false,
    cwd = temp_root,
  })
  git_branches.checkout_async = original_checkout_async
  worktree_statusline.refresh = original_statusline_refresh
  check(statusline_refreshes == 1, "successful branch checkout should refresh lualine's Git context cache")

  local branch_action_keys = {
    ["<C-a>"] = "git_branch_create",
    ["<C-e>"] = "git_branch_rename",
    ["<C-o>"] = "git_branch_recover",
    ["<C-x>"] = "git_branch_safe_delete",
  }
  for key, action in pairs(branch_action_keys) do
    check(
      picker_config.win.input.keys[key][1] == action and picker_config.actions[action] ~= nil,
      ("Git branch picker should bind %s to %s"):format(key, action)
    )
    check(
      vim.startswith(picker_config.actions[action].desc, "Branch · "),
      ("Git branch help should group %s as a branch action"):format(action)
    )
  end
  check(picker_config.win.input.keys["<M-a>"] == nil, "Git branch picker should not require a custom Meta shortcut")
  local original_input = vim.ui.input
  local create_prompt_opened = false
  local original_picker_spinner = package.loaded["snacks.picker.util.spinner"]
  local fetch_progress
  package.loaded["snacks.picker.util.spinner"] = {
    loading = function(message, options)
      fetch_progress = { message = message, options = options, stopped = false }
      function fetch_progress:stop() self.stopped = true end
      return fetch_progress
    end,
  }
  vim.ui.input = function() create_prompt_opened = true end
  picker_config.actions.git_branch_create.action(fake_picker, {
    branch = "main",
    is_remote = false,
    cwd = temp_root,
  })
  check(not create_prompt_opened, "branch creation should wait for its remote fetch")
  check(type(picker_fetch_callback) == "function", "branch creation should fetch before opening its prompt")
  check(
    fetch_progress and fetch_progress.message == "Fetching all remotes...",
    "branch fetch should show progress above its picker"
  )
  picker_fetch_callback(true, nil)
  check(create_prompt_opened, "branch creation should continue after fetch succeeds")
  check(fetch_progress.stopped, "successful branch fetch should stop its picker progress")
  package.loaded["snacks.picker.util.spinner"] = original_picker_spinner
  vim.ui.input = original_input
  worktrees.fetch_async = original_branch_fetch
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
  check(vim.startswith(dirty_text, "● "), "current branches should use the shared active marker")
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
  local long_branch_text = formatted_text({
    branch = long_branch,
    current = false,
    is_remote = false,
    ahead = 2,
    worktree = { primary = false, status_loading = false, dirty = false },
  })
  check(
    long_branch_text:find(long_branch, 1, true) < long_branch_text:find("[WT]", 1, true)
      and long_branch_text:find(long_branch, 1, true) < long_branch_text:find("[clean]", 1, true),
    "branch picker should place full long branch before worktree status"
  )
  check(long_branch_text:find(long_branch, 1, true) ~= nil, "long branch rows should display full branch name")
  local remote_text = formatted_text({
    branch = "origin/" .. long_branch,
    current = false,
    is_remote = true,
  })
  check(
    remote_text:find("origin/" .. long_branch, 1, true) < remote_text:find("[remote]", 1, true),
    "remote branches should place full branch label before their role"
  )
  picker_config.on_close(fake_picker)
  check(list_updates > 0, "Git branch picker status should render asynchronously")
  worktrees.context_async = original_context_async

  do
    local original_worktree_context = worktrees.context
    local original_branch_context_async = worktrees.context_async
    local branch_context_request
    local branch_async_picker_config
    local branch_async_refreshes = 0
    local branch_async_picker = {
      closed = false,
      list = { update = function() end },
      refresh = function() branch_async_refreshes = branch_async_refreshes + 1 end,
      close = function(self)
        self.closed = true
        if branch_async_picker_config and branch_async_picker_config.on_close then
          branch_async_picker_config.on_close(self)
        end
      end,
    }
    worktrees.context = function() error("branch picker must not call synchronous worktree context") end
    worktrees.context_async = function(cwd, callback)
      branch_context_request = { cwd = cwd, callback = callback, cancelled = false }
      return function() branch_context_request.cancelled = true end
    end
    Snacks.picker = function(config)
      branch_async_picker_config = config
      return branch_async_picker
    end
    local branch_async_open = branch_picker.open()
    check(branch_async_open == branch_async_picker, "branch picker should open before worktree context completes")
    check(
      branch_context_request and not branch_context_request.cancelled,
      "branch picker should request context asynchronously"
    )
    branch_async_picker_config.on_close(branch_async_picker)
    check(branch_context_request.cancelled, "closing the branch picker should cancel pending worktree context")
    branch_context_request.callback(context, nil)
    vim.wait(100)
    check(branch_async_refreshes == 0, "late branch context should not refresh a closed picker")
    Snacks.picker = original_picker
    worktrees.context = original_worktree_context
    worktrees.context_async = original_branch_context_async
  end

  local worktree_picker_config
  local worktree_on_close_calls = 0
  local fake_worktree_picker = {
    closed = false,
    list = {
      win = { win = vim.api.nvim_get_current_win() },
      update = function() end,
    },
    close = function(self)
      self.closed = true
      if worktree_picker_config and worktree_picker_config.on_close then
        worktree_on_close_calls = worktree_on_close_calls + 1
        worktree_picker_config.on_close(self)
      end
    end,
  }
  local original_worktree_fetch = worktrees.fetch_async
  local worktree_context_async = worktrees.context_async
  local original_select = vim.ui.select
  local original_input = vim.ui.input
  local original_branch_menu_list_async = git_branches.list_async
  local worktree_fetch_callback
  local add_menu_opened = false
  local add_menu_choices
  local add_menu_callback
  local branch_menu_callback
  local branch_menu_cancelled = false
  local existing_branch_select_opened = false
  local base_revision_select_opened = false
  worktrees.fetch_async = function(_, callback)
    worktree_fetch_callback = callback
    return {}
  end
  worktrees.context_async = function(cwd, callback) callback(worktrees.context(cwd)) end
  git_branches.list_async = function(_, callback)
    branch_menu_callback = callback
    branch_menu_cancelled = false
    return function() branch_menu_cancelled = true end
  end
  Snacks.picker = function(config)
    worktree_picker_config = config
    return fake_worktree_picker
  end
  local worktree_picker_opened, worktree_picker_error = pcall(worktree_picker.open)
  Snacks.picker = original_picker
  check(worktree_picker_opened, "Worktree picker should open: " .. tostring(worktree_picker_error))
  check(
    worktree_picker_config.title == "Git Worktrees  [?] keymaps",
    "Git worktree picker should keep its title compact"
  )
  check(
    worktree_picker_config.win.input.keys["?"][1] == "worktree_keymaps"
      and vim.tbl_contains(worktree_picker_config.win.input.keys["?"].mode, "i"),
    "Git worktree picker should open contextual keymap help directly from input mode"
  )
  check(worktree_picker_config.actions.worktree_keymaps ~= nil, "Git worktree picker should define contextual help")
  check(
    worktree_picker_config.win.input.keys["<S-CR>"] == nil,
    "Git worktree picker should not bind terminal-dependent Shift+Enter"
  )
  local worktree_action_keys = {
    ["<C-t>"] = "worktree_open_tab",
    ["<C-a>"] = "worktree_add_menu",
    ["<C-e>"] = "worktree_remove",
    ["<C-o>"] = "worktree_restore_session",
    ["<C-r>"] = "worktree_refresh",
    ["<C-x>"] = "worktree_maintenance_menu",
  }
  for key, action in pairs(worktree_action_keys) do
    check(
      worktree_picker_config.win.input.keys[key][1] == action and worktree_picker_config.actions[action] ~= nil,
      ("Worktree picker should bind %s to %s"):format(key, action)
    )
    check(
      vim.startswith(worktree_picker_config.actions[action].desc, "Worktree · "),
      ("Git worktree help should group %s as a worktree action"):format(action)
    )
  end
  for _, key in ipairs({ "<M-a>", "<M-c>", "<M-d>", "<M-f>", "<M-n>", "<M-p>", "<M-r>", "<M-s>", "<M-x>" }) do
    check(
      worktree_picker_config.win.input.keys[key] == nil,
      ("Worktree picker should not define custom Meta mapping %s"):format(key)
    )
  end
  vim.ui.select = function(choices, opts, callback)
    add_menu_opened = true
    if opts.prompt == "Add worktree: " then
      add_menu_choices, add_menu_callback = choices, callback
    elseif opts.prompt == "Create worktree from existing branch: " then
      existing_branch_select_opened = true
    elseif opts.prompt == "Base revision (Enter keeps HEAD): " then
      base_revision_select_opened = true
    end
  end
  worktree_picker_config.actions.worktree_add_menu.action(fake_worktree_picker)
  check(not add_menu_opened, "worktree creation should fetch before opening its add menu")
  check(type(worktree_fetch_callback) == "function", "worktree creation should start an automatic fetch")
  worktree_fetch_callback(true, nil)
  check(
    vim.wait(1000, function() return add_menu_opened end, 20),
    "worktree creation should open its add menu after refreshed Git context"
  )
  check(worktree_on_close_calls > 0, "picker close should invalidate its menu before scheduled branch selection")
  check(
    #add_menu_choices == 2 and type(add_menu_callback) == "function",
    "worktree add menu should expose both branch modes"
  )
  add_menu_callback(add_menu_choices[1])
  check(
    vim.wait(1000, function() return type(branch_menu_callback) == "function" end, 20),
    "existing worktree mode should start asynchronous branch discovery"
  )
  local reopened_picker_config
  local reopened_picker = {
    closed = false,
    list = { update = function() end },
    close = function(self)
      self.closed = true
      if reopened_picker_config and reopened_picker_config.on_close then reopened_picker_config.on_close(self) end
    end,
  }
  local saved_picker = Snacks.picker
  Snacks.picker = function(config)
    reopened_picker_config = config
    return reopened_picker
  end
  local reopened, reopen_error = pcall(worktree_picker.open)
  Snacks.picker = saved_picker
  check(reopened, "reopening the worktree picker should succeed: " .. tostring(reopen_error))
  check(branch_menu_cancelled, "closing the worktree picker should cancel stale branch discovery")
  branch_menu_callback({ { branch = "main", commit = "main", is_remote = false } })
  vim.wait(100)
  check(not existing_branch_select_opened, "stale existing-branch discovery must not open a selection prompt")

  branch_menu_callback = nil
  add_menu_opened = false
  vim.ui.input = function(opts, callback)
    if opts.prompt == "New branch: " then callback("feature/menu") end
  end
  reopened_picker_config.actions.worktree_new.action(reopened_picker)
  check(
    vim.wait(1000, function() return type(branch_menu_callback) == "function" end, 20),
    "new worktree mode should start asynchronous branch discovery"
  )
  branch_menu_callback({ { branch = "main", commit = "main", is_remote = false } })
  check(
    vim.wait(1000, function() return base_revision_select_opened end, 20),
    "new worktree mode should open its base selection after discovery"
  )
  reopened_picker_config.on_close(reopened_picker)
  git_branches.list_async = original_branch_menu_list_async
  worktrees.fetch_async = original_worktree_fetch
  worktrees.context_async = worktree_context_async
  vim.ui.select = original_select
  vim.ui.input = original_input
  local long_worktree = {
    path = vim.fs.joinpath(vim.fs.dirname(temp_root), "extremely-long-worktree-display-name"),
    branch = long_branch,
    head = base_head,
    primary = false,
    current = false,
    status_loading = false,
    dirty = false,
    ahead = 2,
  }
  local long_worktree_chunks = worktree_picker_config.format({ worktree = long_worktree })
  local long_worktree_text = table.concat(vim.tbl_map(function(chunk) return chunk[1] end, long_worktree_chunks))
  check(
    long_worktree_text:find(long_branch, 1, true) < long_worktree_text:find("[extremely", 1, true)
      and long_worktree_text:find(long_branch, 1, true) < long_worktree_text:find("[clean]", 1, true),
    "worktree picker should place the full branch before worktree and status labels"
  )
  check(
    not long_worktree_text:find(long_worktree.path, 1, true),
    "worktree rows should omit the long path while retaining the full branch"
  )
  local primary_worktree_text =
    table.concat(vim.tbl_map(
      function(chunk) return chunk[1] end,
      worktree_picker_config.format({
        worktree = {
          path = temp_root,
          branch = "main",
          head = base_head,
          primary = true,
          current = true,
          status_loading = false,
          dirty = false,
        },
      })
    ))
  local _, primary_count = primary_worktree_text:gsub("%[primary%]", "")
  check(
    primary_count == 1
      and primary_worktree_text:find("main", 1, true) < primary_worktree_text:find("[primary]", 1, true),
    "primary worktree rows should show the branch first and the primary role only once"
  )
  check(vim.startswith(primary_worktree_text, "● "), "current worktrees should use the shared active marker")
  local preview_lines
  local preview_buf = vim.api.nvim_create_buf(false, true)
  worktree_picker_config.preview({
    item = { worktree = long_worktree },
    buf = preview_buf,
    preview = {
      set_title = function() end,
      set_lines = function(_, lines) preview_lines = lines end,
    },
  })
  local preview_text = table.concat(preview_lines or {}, "\n")
  check(
    preview_text:find(long_branch, 1, true) and preview_text:find(long_worktree.path, 1, true),
    "worktree preview should retain the full branch and path"
  )
  vim.api.nvim_buf_delete(preview_buf, { force = true })
  worktree_picker_config.on_close(fake_worktree_picker)

  do
    local original_open_context_async = worktrees.context_async
    local original_open_picker = Snacks.picker
    local pending_open_context = {}
    local open_picker_configs = {}
    worktrees.context_async = function(cwd, callback)
      local request = { cwd = cwd, callback = callback, cancelled = false }
      pending_open_context[#pending_open_context + 1] = request
      return function() request.cancelled = true end
    end
    Snacks.picker = function(config)
      open_picker_configs[#open_picker_configs + 1] = config
      local picker = {
        closed = false,
        list = { update = function() end },
        close = function(self)
          self.closed = true
          if config.on_close then config.on_close(self) end
        end,
      }
      return picker
    end
    local pending_open = worktree_picker.open()
    check(pending_open == nil, "worktree picker should return before async context is ready")
    check(
      #pending_open_context == 1 and #open_picker_configs == 0,
      "worktree picker should not block or build UI before context"
    )
    local reopened_open = worktree_picker.open()
    check(reopened_open == nil and pending_open_context[1].cancelled, "reopening should cancel stale worktree context")
    check(
      #pending_open_context == 2 and #open_picker_configs == 0,
      "reopening should begin a fresh async context request"
    )
    pending_open_context[1].callback(context, nil)
    vim.wait(100)
    check(#open_picker_configs == 0, "stale worktree context must not open a picker")
    pending_open_context[2].callback(context, nil)
    check(
      vim.wait(1000, function() return #open_picker_configs == 1 end, 10),
      "current context should open the worktree picker"
    )
    open_picker_configs[1].on_close({ closed = true })
    Snacks.picker = original_open_picker
    worktrees.context_async = original_open_context_async
  end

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
    worktrees.display_name(new_worktree):match("^%a+%d%d$") ~= nil,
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
  end, function(stage) removal_stages[#removal_stages + 1] = stage end)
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
  local remote_only_branch = "vw/refill-performance/add-machine-error-view"
  run({ "git", "branch", remote_only_branch, "main" }, temp_root)
  run({ "git", "push", "-q", "origin", remote_only_branch }, temp_root)
  run({ "git", "branch", "-D", remote_only_branch }, temp_root)
  run({ "git", "update-ref", "-d", "refs/remotes/origin/" .. remote_only_branch }, temp_root)
  local fetch_done, fetch_ok, fetch_error = false, false, nil
  worktrees.fetch_async(context, function(fetched, fetch_err)
    fetch_ok, fetch_error, fetch_done = fetched, fetch_err, true
  end)
  check(not fetch_done, "fetch must not block while Git contacts remotes")
  check(vim.wait(3000, function() return fetch_done end, 20), "fetch should complete")
  check(fetch_ok, "fetch failed: " .. tostring(fetch_error))
  run({ "git", "show-ref", "--verify", "refs/remotes/origin/" .. remote_only_branch }, temp_root)

  local checkout_done, checkout_ok, checkout_error, checked_out_branch = false, false, nil, nil
  git_branches.checkout_async(
    {
      branch = "origin/" .. remote_only_branch,
      is_remote = true,
    },
    temp_root,
    function(switched, checkout_err, branch)
      checkout_ok, checkout_error, checked_out_branch, checkout_done = switched, checkout_err, branch, true
    end
  )
  check(not checkout_done, "remote branch checkout must not block")
  check(vim.wait(3000, function() return checkout_done end, 20), "remote branch checkout should complete")
  check(checkout_ok, "remote branch checkout failed: " .. tostring(checkout_error))
  check(checked_out_branch == remote_only_branch, "remote checkout should report the local branch name")
  check(
    vim.trim(run({ "git", "branch", "--show-current" }, temp_root).stdout) == remote_only_branch,
    "remote-only checkout should create and switch to a local branch instead of detaching HEAD"
  )
  check(
    vim.trim(run({ "git", "rev-parse", "--abbrev-ref", "@{upstream}" }, temp_root).stdout)
      == "origin/" .. remote_only_branch,
    "remote-only checkout should configure the selected remote ref as upstream"
  )
  run({ "git", "switch", "-q", "main" }, temp_root)
  run({ "git", "branch", "-d", remote_only_branch }, temp_root)

  local tracking_done, tracking_created, tracking_error = false, false, nil
  git_branches.create_async(
    "feature/tracking-test",
    {
      branch = "origin/" .. remote_only_branch,
      is_remote = true,
    },
    temp_root,
    function(created_ok, create_err)
      tracking_created, tracking_error, tracking_done = created_ok, create_err, true
    end
  )
  check(vim.wait(3000, function() return tracking_done end, 20), "tracking branch creation should complete")
  check(tracking_created, "tracking branch creation failed: " .. tostring(tracking_error))
  check(
    vim.trim(run({ "git", "rev-parse", "--abbrev-ref", "@{upstream}" }, temp_root).stdout)
      == "origin/" .. remote_only_branch,
    "creating from a remote selection should configure its upstream"
  )
  run({ "git", "switch", "-q", "main" }, temp_root)
  run({ "git", "branch", "-d", "feature/tracking-test" }, temp_root)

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
