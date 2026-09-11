local repo = require("core.git.repo")

local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_system = vim.system
local pending = {}

local function fake_system(command, opts, callback)
  local process = {
    command = command,
    opts = opts,
    killed = false,
    signal = nil,
  }
  function process:kill(signal)
    self.killed = true
    self.signal = signal
  end
  pending[#pending + 1] = { process = process, callback = callback }
  return process
end

local function reset_pending() pending = {} end

local function complete(index, result) pending[index].callback(result) end

local function wait_for(predicate, message) check(vim.wait(1000, predicate, 10), message) end

local function flush()
  local flushed = false
  vim.schedule(function() flushed = true end)
  check(vim.wait(1000, function() return flushed end, 10), "scheduled Git callback should be delivered")
end

do
  local statuses = repo.parse_status(
    " M tracked.lua\0M  staged.lua\0?? dir/new file.lua\0R  renamed.lua\0old.lua\0UU conflicted.lua\0"
  )
  check(statuses["tracked.lua"] == " M", "status parser should preserve an unstaged status")
  check(statuses["staged.lua"] == "M ", "status parser should preserve a staged status")
  check(statuses["dir/new file.lua"] == "??", "status parser should preserve untracked paths containing spaces")
  check(statuses["renamed.lua"] == "R ", "status parser should use the destination of a rename")
  check(statuses["old.lua"] == nil, "status parser should consume the rename source path")
  check(statuses["conflicted.lua"] == "UU", "status parser should preserve an unmerged status")
end

vim.system = fake_system

do
  reset_pending()
  local callback_count, context, context_error
  local cancel = repo.context_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    context, context_error = result, error
  end)
  check(type(cancel) == "function", "repository context should return a cancellation function")
  check(#pending == 1, "repository context should use one Git process")
  check(
    vim.deep_equal(pending[1].process.command, { "git", "rev-parse", "--show-toplevel", "--abbrev-ref", "HEAD" }),
    "repository context should use the exact combined argv"
  )
  check(
    pending[1].process.opts.cwd == "/repo" and pending[1].process.opts.text == true,
    "repository context should preserve its captured cwd and text mode"
  )
  check(not callback_count, "repository context should not invoke its callback inline")

  complete(1, { code = 0, stdout = "/repo\nfeature/test\n", stderr = "" })
  wait_for(function() return callback_count == 1 end, "repository context should complete asynchronously")
  check(
    context and context.root == "/repo" and context.branch == "feature/test",
    "repository context should preserve values"
  )
  check(context_error == nil, "successful repository context should not report an error")
  complete(1, { code = 0, stdout = "late\n", stderr = "" })
  flush()
  check(callback_count == 1, "repository context callback should run exactly once")
end

do
  reset_pending()
  local callback_count, statuses, status_error
  local cancel = repo.status_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    statuses, status_error = result, error
  end)
  check(type(cancel) == "function", "repository status should return a cancellation function")
  check(#pending == 1, "repository status should use one Git process")
  check(
    vim.deep_equal(pending[1].process.command, {
      "git",
      "--no-optional-locks",
      "status",
      "--porcelain=v1",
      "-z",
      "--untracked-files=all",
    }),
    "repository status should use the exact non-locking porcelain argv"
  )
  check(
    pending[1].process.opts.cwd == "/repo" and pending[1].process.opts.text == true,
    "repository status should preserve its captured cwd and text mode"
  )
  complete(1, { code = 0, stdout = " M tracked.lua\0?? new.lua\0", stderr = "" })
  wait_for(function() return callback_count == 1 end, "repository status should complete asynchronously")
  check(statuses and statuses["tracked.lua"] == " M" and statuses["new.lua"] == "??", "status result should be parsed")
  check(status_error == nil, "successful repository status should not report an error")
end

do
  reset_pending()
  local callback_count
  local cancel = repo.status_async("/repo", function() callback_count = (callback_count or 0) + 1 end)
  cancel()
  check(pending[1].process.killed and pending[1].process.signal == 15, "status cancellation should terminate Git")
  complete(1, { code = 0, stdout = " M late.lua\0", stderr = "" })
  flush()
  check(not callback_count, "status cancellation should suppress late callbacks")
end

do
  reset_pending()
  local callback_count, context, context_error
  repo.context_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    context, context_error = result, error
  end)
  complete(1, { code = 128, stdout = "", stderr = "not a repository" })
  wait_for(function() return callback_count == 1 end, "repository failure should complete asynchronously")
  check(context == nil, "repository failure should not return a context")
  check(context_error == "not a repository", "repository failure should preserve Git stderr")
  check(#pending == 1, "repository failure should use only the combined process")
end

do
  reset_pending()
  local callback_count, context, context_error
  repo.context_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    context, context_error = result, error
  end)
  complete(1, { code = 0, stdout = "/repo\n", stderr = "" })
  wait_for(function() return callback_count == 1 end, "empty branch output should complete asynchronously")
  check(context == nil, "empty branch output should not return a context")
  check(context_error == "Git returned an empty branch name", "empty branch output should be reported")
end

do
  reset_pending()
  local callback_count
  local cancel = repo.context_async("/repo", function() callback_count = (callback_count or 0) + 1 end)
  check(#pending == 1, "cancellation case should start context discovery")
  cancel()
  check(pending[1].process.killed and pending[1].process.signal == 15, "cancellation should terminate Git")
  complete(1, { code = 0, stdout = "/repo\nfeature/test\n", stderr = "" })
  flush()
  check(not callback_count and #pending == 1, "cancellation should suppress late callbacks")
end

vim.system = original_system

if #failures > 0 then
  io.stderr:write(
    ("Git repository async test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Git repository async test passed: %d assertions"):format(assertions))
