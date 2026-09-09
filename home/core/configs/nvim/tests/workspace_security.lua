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
check(vim.fn.exists(":WorkspaceTrustList") == 2, "trust-list command should be registered")
local security_source = table.concat(vim.fn.readfile("lua/core/workspace_security.lua"), "\n")
check(
  security_source:find('vim.cmd({ cmd = "qall", bang = true })', 1, true) ~= nil,
  "the explicit trust-prompt Quit action should discard its modified picker scratch buffer"
)
local quarantined_buf = vim.api.nvim_create_buf(false, true)
vim.b[quarantined_buf].workspace_security_quarantined = true
check(not security.is_buffer_allowed(quarantined_buf), "quarantined buffers must reject project tooling")
vim.b[quarantined_buf].workspace_security_quarantined = nil
check(security.is_buffer_allowed(quarantined_buf), "ordinary buffers in a trusted workspace should allow tooling")
vim.api.nvim_buf_delete(quarantined_buf, { force = true })

local temp_root = vim.fn.tempname()
local primary = vim.fs.joinpath(temp_root, "project")
local nested = vim.fs.joinpath(primary, "src", "module")
local worktree = vim.fs.joinpath(temp_root, "project-willow38")
local worktree_child = vim.fs.joinpath(worktree, "src")
local plain_project = vim.fs.joinpath(temp_root, "plain")
local plain_child = vim.fs.joinpath(plain_project, "src", "module.lua")
local database = vim.fs.joinpath(temp_root, "state", "workspace-trust.json")

vim.fn.mkdir(vim.fs.joinpath(primary, ".git"), "p")
vim.fn.mkdir(vim.fs.joinpath(primary, ".git", "worktrees", "willow38"), "p")
vim.fn.mkdir(nested, "p")
vim.fn.mkdir(worktree_child, "p")
vim.fn.mkdir(vim.fs.dirname(plain_child), "p")
vim.fn.writefile({ "return true" }, plain_child)
vim.fn.writefile(
  { "gitdir: " .. vim.fs.joinpath(primary, ".git", "worktrees", "willow38") },
  vim.fs.joinpath(worktree, ".git")
)
vim.fn.writefile(
  { vim.fs.joinpath(worktree, ".git") },
  vim.fs.joinpath(primary, ".git", "worktrees", "willow38", "gitdir")
)

local primary_root = security.resolve_root(nested)
local worktree_root = security.resolve_root(worktree_child)
check(primary_root == vim.uv.fs_realpath(primary), "nested paths should resolve to the primary Git workspace")
check(worktree_root == vim.uv.fs_realpath(worktree), "a linked worktree should resolve as its own workspace")
check(primary_root ~= worktree_root, "primary and linked worktrees must have separate trust identities")
local empty_marker = vim.fs.joinpath(nested, ".git")
vim.fn.mkdir(empty_marker, "p")
check(
  security.resolve_root(nested) == primary_root,
  "an empty nested .git directory should not split the parent workspace"
)
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(empty_marker, "HEAD"))
check(
  security.resolve_root(nested) == vim.uv.fs_realpath(nested),
  "a non-empty nested .git directory should retain its own buffer boundary"
)
check(
  security.workspace_for_path(plain_child, plain_project) == vim.uv.fs_realpath(plain_project),
  "nested files should remain inside their non-Git launch workspace"
)
check(
  security.workspace_for_path(worktree_child, primary_root) == worktree_root,
  "a nested Git checkout should retain its own buffer boundary"
)
local commit_message = vim.fs.joinpath(primary, ".git", "worktrees", "willow38", "COMMIT_EDITMSG")
check(
  security.is_git_editor_artifact(commit_message, worktree_root),
  "the exact linked-worktree commit message should be recognized as an editor artifact"
)
check(
  not security.is_git_editor_artifact(
    vim.fs.joinpath(primary, ".git", "worktrees", "willow38", "MERGE_MSG"),
    worktree_root
  ),
  "other files in the linked-worktree gitdir must not inherit the editor exception"
)
local forged_worktree = vim.fs.joinpath(temp_root, "project-forged")
vim.fn.mkdir(forged_worktree, "p")
vim.fn.writefile(
  { "gitdir: " .. vim.fs.joinpath(primary, ".git", "worktrees", "willow38") },
  vim.fs.joinpath(forged_worktree, ".git")
)
check(
  not security.is_git_editor_artifact(commit_message, forged_worktree),
  "a one-way .git pointer must not impersonate the linked worktree"
)
local safe_primary, safe_primary_error = require("core.git.worktrees").safe_primary(worktree)
check(
  safe_primary == primary_root,
  "safe worktree navigation should resolve the validated primary checkout: " .. tostring(safe_primary_error)
)
check(not security.is_persistently_trusted(primary_root, database), "a new workspace should be untrusted by default")

local trusted, trust_error = security.set_persistent_trust(primary_root, true, database)
check(trusted, "persistent trust should be written: " .. tostring(trust_error))
check(security.is_persistently_trusted(primary_root, database), "the exact trusted workspace should be recognized")
check(
  not security.is_persistently_trusted(worktree_root, database),
  "trusting the primary checkout must not trust a linked worktree"
)
local second_trusted, second_error = security.set_persistent_trust(worktree_root, true, database)
check(second_trusted, "a second trust update should merge safely: " .. tostring(second_error))
local trusted_paths = security.list_persistent_trust(database)
check(
  vim.tbl_contains(trusted_paths, primary_root) and vim.tbl_contains(trusted_paths, worktree_root),
  "persistent trust updates should retain entries written before the lock was acquired"
)
check(
  vim.uv.fs_stat(database .. ".lock") == nil,
  "the trust database lock should be released after a successful update"
)

local selections = 0
local removed_notification = false
security.open_trust_list({
  database = database,
  select = function(items, _, callback)
    selections = selections + 1
    callback(selections == 1 and worktree_root or "Forget")
  end,
  notify = function(key) removed_notification = removed_notification or key == "workspace_trust_removed" end,
})
check(selections == 2, "trust manager should confirm before forgetting a workspace")
check(removed_notification, "trust manager should report the removed workspace")
check(
  not security.is_persistently_trusted(worktree_root, database)
    and security.is_persistently_trusted(primary_root, database),
  "trust manager should remove only the selected workspace"
)

check(
  security.set_persistent_trust(security.root, true, database),
  "current workspace should be trustable in test storage"
)
local restarted_current = false
selections = 0
security.open_trust_list({
  database = database,
  select = function(_, _, callback)
    selections = selections + 1
    callback(selections == 1 and security.root or "Forget")
  end,
  notify = function() end,
  restart = function() restarted_current = true end,
})
check(restarted_current, "forgetting the current workspace should restart it safely")
check(
  not security.is_persistently_trusted(security.root, database),
  "trust manager should remove the current workspace before restarting"
)

local session = require("core.workspace_security.session")
local token, token_error = session.issue(primary_root)
check(token ~= nil, "session trust should issue a random grant: " .. tostring(token_error))
check(
  type(vim.env.NVIM_WORKSPACE_TRUST_TOKEN) == "string",
  "session grant should be exposed only for the restart handoff"
)
local function grant_path(current_token)
  return vim.fs.joinpath(
    vim.fn.stdpath("state"),
    "workspace-security",
    "session-grants",
    "trust-" .. current_token .. ".json"
  )
end
check(
  vim.uv.fs_stat(grant_path(token)) ~= nil,
  "session grant must use stable state storage visible to the restarted process"
)
check(session.consume(primary_root), "the restarted process should consume a matching session grant")
check(vim.env.NVIM_WORKSPACE_TRUST_TOKEN == nil, "session trust must be removed from the child environment")
check(not session.consume(primary_root), "a session trust grant must be single-use")

token = session.issue(primary_root)
local child_grant = grant_path(token)
local child = vim
  .system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "--cmd",
    "set runtimepath^=" .. vim.fn.fnameescape(vim.fn.stdpath("config")),
    "+lua if not require('core.workspace_security.session').consume("
      .. string.format("%q", primary_root)
      .. ") then vim.cmd('cquit 1') end",
    "+qa",
  }, {
    env = { NVIM_WORKSPACE_TRUST_TOKEN = token },
    text = true,
  })
  :wait()
vim.env.NVIM_WORKSPACE_TRUST_TOKEN = nil
check(child.code == 0, "a fresh Neovim process should consume session trust: " .. tostring(child.stderr))
check(vim.uv.fs_stat(child_grant) == nil, "consumed session grants should not remain on disk")

token = session.issue(primary_root)
check(token ~= nil and not session.consume(worktree_root), "a session grant must not trust another worktree")
check(vim.env.NVIM_WORKSPACE_TRUST_TOKEN == nil, "a rejected session grant must still clear the environment")

local forgotten, forget_error = security.set_persistent_trust(primary_root, false, database)
check(forgotten, "persistent trust should be removable: " .. tostring(forget_error))
check(not security.is_persistently_trusted(primary_root, database), "forgotten workspace trust should no longer match")

local function launch_probe(env, cwd, argument)
  local child = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "--cmd",
      "set runtimepath^=" .. vim.fn.fnameescape(vim.fn.stdpath("config")),
      "--cmd",
      "lua local s=require('core.workspace_security');" .. "s.initialize({test_trusted=true})",
      argument or plain_child,
      "+lua local s=require('core.workspace_security');"
        .. "io.write(s.root .. '|' .. vim.fn.getcwd() .. '|'"
        .. " .. tostring(vim.env.NVIM_WORKSPACE_RESTART_CWD))",
      "+qa!",
    }, {
      cwd = cwd or primary,
      env = env,
      text = true,
    })
    :wait()
  return child, vim.trim(child.stdout or "")
end

local fresh_child, fresh_launch = launch_probe()
check(fresh_child.code == 0, "fresh launch root probe should exit successfully: " .. tostring(fresh_child.stderr))
check(
  fresh_launch
    == vim.uv.fs_realpath(vim.fs.dirname(plain_child))
      .. "|"
      .. vim.uv.fs_realpath(vim.fs.dirname(plain_child))
      .. "|nil",
  "an explicit file should define and align the workspace on a fresh launch"
)

local restarted_child, restarted_launch = launch_probe({
  NVIM_WORKSPACE_RESTART_CWD = vim.uv.fs_realpath(primary),
})
check(
  restarted_child.code == 0,
  "managed restart root probe should exit successfully: " .. tostring(restarted_child.stderr)
)
check(
  restarted_launch == primary_root .. "|" .. primary_root .. "|nil",
  "a managed restart should prefer cwd and consume its one-shot launch marker"
)

vim.fn.writefile({ "Generated commit message" }, commit_message)
local git_editor_child, git_editor_launch = launch_probe(nil, worktree, commit_message)
check(
  git_editor_child.code == 0,
  "linked-worktree Git editor root probe should exit successfully: " .. tostring(git_editor_child.stderr)
)
check(
  git_editor_launch == worktree_root .. "|" .. worktree_root .. "|nil",
  "a validated linked-worktree commit message should retain the worktree cwd"
)

vim.fn.delete(temp_root, "rf")
print(("Workspace security test passed: %d assertions"):format(assertions))
