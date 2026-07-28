local worktrees = require("core.git.worktrees")
local worktree_statusline = require("plugins.lualine.worktree")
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
  "",
}, "\0"))
check(#parsed == 2, "porcelain parser should return both worktrees")
check(parsed[1].branch == "main", "porcelain parser should shorten local branch refs")
check(parsed[2].detached, "porcelain parser should preserve detached state")
check(parsed[2].locked == "maintenance", "porcelain parser should preserve locked reason")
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

  check(worktrees.restart_available(), "Neovim 0.12 native :restart should be available")
end, debug.traceback)

vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Worktree tests passed: %d assertions"):format(assertions))
