local feature = require("core.git.feature")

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

local temp_root = vim.fn.tempname()
local repo = vim.fs.joinpath(temp_root, "repo")
vim.fn.mkdir(repo, "p")

run({ "init", "-q", "-b", "main" }, repo)
run({ "config", "user.email", "feature@example.invalid" }, repo)
run({ "config", "user.name", "Feature Test" }, repo)
run({ "config", "commit.gpgsign", "false" }, repo)
vim.fn.writefile({ "base" }, vim.fs.joinpath(repo, "feature.txt"))
run({ "add", "feature.txt" }, repo)
run({ "commit", "-q", "-m", "base" }, repo)

run({ "switch", "-q", "-c", "feature/test" }, repo)
vim.fn.writefile({ "feature line" }, vim.fs.joinpath(repo, "feature.txt"))
run({ "add", "feature.txt" }, repo)
run({ "commit", "-q", "-m", "feature" }, repo)
local feature_commit = run({ "rev-parse", "HEAD" }, repo)

run({ "switch", "-q", "main" }, repo)
vim.fn.writefile({ "main-only" }, vim.fs.joinpath(repo, "main.txt"))
run({ "add", "main.txt" }, repo)
run({ "commit", "-q", "-m", "main work" }, repo)
run({ "merge", "-q", "--no-ff", "feature/test", "-m", "merge feature" }, repo)
local merge_commit = run({ "rev-parse", "HEAD" }, repo)

local original_cwd = vim.fn.getcwd()
vim.cmd.lcd(repo)
local resolved, resolve_error = feature.resolve_line_commit("feature.txt", 1)
vim.cmd.lcd(original_cwd)

check(resolve_error == nil, "merged line resolution should succeed: " .. tostring(resolve_error))
check(resolved and resolved.commit == merge_commit, "merged feature line should resolve to its no-ff merge commit")
check(resolved and resolved.kind == "merge", "merged feature line should be classified as a merge")
check(
  resolved and resolved.detail:find("merged into main", 1, true) ~= nil,
  "merged feature detail should identify the target branch"
)
check(feature_commit ~= merge_commit, "test graph must keep the feature and merge commits distinct")

local selected = feature._test.last_common_ancestry_commit(
  { "newest", "middle", "oldest" },
  { "other", "newest", "oldest" }
)
check(selected == "oldest", "Lua merge selection should preserve the pipeline's last ancestry match")

if #failures > 0 then
  io.stderr:write(("Git feature test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Git feature test passed: %d assertions"):format(assertions))
