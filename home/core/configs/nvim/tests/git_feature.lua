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

local async_resolved, async_error
feature.resolve_line_commit_async("feature.txt", 1, repo, function(result, error)
  async_resolved, async_error = result, error
end)
check(async_resolved == nil and async_error == nil, "async feature resolution should not invoke its callback inline")
check(
  vim.wait(3000, function() return async_resolved ~= nil or async_error ~= nil end, 10),
  "async feature resolution should complete"
)
check(async_error == resolve_error, "async feature resolution should preserve the sync error result")
check(vim.deep_equal(async_resolved, resolved), "async feature resolution should match the sync result exactly")

local original_system = vim.system
local pending_process
local pending_callback
vim.system = function(command, opts, callback)
  local process = { command = command, opts = opts, killed = false, signal = nil }
  function process:kill(signal)
    self.killed = true
    self.signal = signal
  end
  pending_process, pending_callback = process, callback
  return process
end
local cancelled_callback_count = 0
local cancel = feature.resolve_line_commit_async(
  "feature.txt",
  1,
  repo,
  function() cancelled_callback_count = cancelled_callback_count + 1 end
)
check(
  vim.deep_equal(pending_process.command, { "git", "blame", "-L", "1,1", "--porcelain", "feature.txt" }),
  "async feature resolution should start with the exact blame argv"
)
check(
  pending_process.opts.cwd == repo and pending_process.opts.text == true,
  "async feature resolution should capture cwd"
)
cancel()
check(pending_process.killed and pending_process.signal == 15, "async feature cancellation should kill Git")
pending_callback({ code = 0, stdout = feature_commit .. " 1 1 1\n", stderr = "" })
vim.wait(100)
check(cancelled_callback_count == 0, "async feature cancellation should suppress late callbacks")
vim.system = original_system

local selected = feature._test.last_common_ancestry_commit(
  { "newest", "middle", "oldest" },
  { "other", "newest", "oldest" }
)
check(selected == "oldest", "Lua merge selection should preserve the pipeline's last ancestry match")

if #failures > 0 then
  io.stderr:write(
    ("Git feature test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Git feature test passed: %d assertions"):format(assertions))
