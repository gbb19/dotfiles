local security = require("core.workspace_security")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

check(security.is_trusted(), "the test harness should explicitly start in trusted mode")
check(vim.fn.exists(":WorkspaceStatus") == 2, "workspace status command should be registered")
check(vim.fn.exists(":WorkspaceTrustOnce") == 2, "session trust command should be registered")
check(vim.fn.exists(":WorkspaceTrust") == 2, "persistent trust command should be registered")
check(vim.fn.exists(":WorkspaceSafe") == 2, "safe-mode command should be registered")
check(vim.fn.exists(":WorkspaceForget") == 2, "forget-trust command should be registered")

local temp_root = vim.fn.tempname()
local primary = vim.fs.joinpath(temp_root, "project")
local nested = vim.fs.joinpath(primary, "src", "module")
local worktree = vim.fs.joinpath(primary, ".worktrees", "willow38")
local worktree_child = vim.fs.joinpath(worktree, "src")
local database = vim.fs.joinpath(temp_root, "state", "workspace-trust.json")

vim.fn.mkdir(vim.fs.joinpath(primary, ".git"), "p")
vim.fn.mkdir(vim.fs.joinpath(primary, ".git", "worktrees", "willow38"), "p")
vim.fn.mkdir(nested, "p")
vim.fn.mkdir(worktree_child, "p")
vim.fn.writefile(
  { "gitdir: " .. vim.fs.joinpath(primary, ".git", "worktrees", "willow38") },
  vim.fs.joinpath(worktree, ".git")
)

local primary_root = security.resolve_root(nested)
local worktree_root = security.resolve_root(worktree_child)
check(primary_root == vim.uv.fs_realpath(primary), "nested paths should resolve to the primary Git workspace")
check(worktree_root == vim.uv.fs_realpath(worktree), "a linked worktree should resolve as its own workspace")
check(primary_root ~= worktree_root, "primary and linked worktrees must have separate trust identities")
local safe_primary, safe_primary_error = require("core.git.worktrees").safe_primary(worktree)
check(
  safe_primary == primary_root,
  "safe worktree navigation should resolve the validated primary checkout: " .. tostring(safe_primary_error)
)
check(
  not security.is_persistently_trusted(primary_root, database),
  "a new workspace should be untrusted by default"
)

local trusted, trust_error = security.set_persistent_trust(primary_root, true, database)
check(trusted, "persistent trust should be written: " .. tostring(trust_error))
check(
  security.is_persistently_trusted(primary_root, database),
  "the exact trusted workspace should be recognized"
)
check(
  not security.is_persistently_trusted(worktree_root, database),
  "trusting the primary checkout must not trust a linked worktree"
)

local forgotten, forget_error = security.set_persistent_trust(primary_root, false, database)
check(forgotten, "persistent trust should be removable: " .. tostring(forget_error))
check(
  not security.is_persistently_trusted(primary_root, database),
  "forgotten workspace trust should no longer match"
)

vim.fn.delete(temp_root, "rf")
print(("Workspace security test passed: %d assertions"):format(assertions))
