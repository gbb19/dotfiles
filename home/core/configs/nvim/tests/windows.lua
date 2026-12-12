local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function executable(available)
  return function(command) return available[command] and 1 or 0 end
end

local files_test = require("plugins.snacks.files")._test
check(
  vim.deep_equal(files_test.source_config(true, executable({ fd = true, rg = true })), { cmd = "fd" }),
  "Windows file discovery should prefer fd"
)
check(
  vim.deep_equal(files_test.source_config(true, executable({ rg = true })), { cmd = "rg" }),
  "Windows file discovery should use rg when fd is absent"
)
check(
  vim.deep_equal(files_test.source_config(true, executable({})), { cmd = "rg" }),
  "Windows file discovery must not select find.exe"
)

local lsp_path = require("plugins.lsp.path")
check(
  lsp_path.prepend("C:\\nvim-data\\mason\\bin", "C:\\Windows\\System32", "\\")
    == "C:\\nvim-data\\mason\\bin;C:\\Windows\\System32",
  "Windows Mason PATH should use a semicolon"
)

local terminal = require("plugins.snacks.terminal")
check(
  terminal.resolve_shell(function() return "C:\\Program Files\\Git\\bin\\zsh.exe" end, "pwsh.exe", true) == "pwsh.exe",
  "Windows terminals should retain the configured native shell"
)

local close_guard = require("core.workspace_tab_close")
local close_test = close_guard._test
check(
  close_test.windows_snapshot_state('{"Name":"powershell.exe","ChildCount":0}') == "idle-shell",
  "an idle Windows PowerShell should be safe to close"
)
check(
  close_test.windows_snapshot_state('{"Name":"cmd.exe","ChildCount":1}') == "active-child",
  "a Windows shell with a direct child should block close"
)
check(
  close_test.windows_snapshot_state('{"Name":"node.exe","ChildCount":0}') == "active-child",
  "a direct non-shell terminal process should block close"
)
check(close_test.windows_snapshot_state("invalid") == "inspection-unavailable", "invalid CIM output should fail closed")

local selected = require("core.git.feature")._test.last_common_ancestry_commit(
  { "merge-new", "merge-old" },
  { "head", "merge-new", "merge-old" }
)
check(selected == "merge-old", "merge-base selection should not depend on POSIX text tools")

local paths = require("core.workspace_path")
check(paths.join("//server/share/repo", ".git") == "//server/share/repo/.git", "preserve the UNC prefix")
check(paths.parent("//server/share") == nil, "Git discovery must stop at the UNC share")
check(paths.parent([[\\server\share]]) == nil, "native UNC separators should delimit the same share")
check(paths.parent("//server/share/repo") == "//server/share", "inspect the root of the share")

local fixture = vim.fn.tempname()
local primary = paths.join(fixture, "primary")
local linked = paths.join(fixture, "linked")
local metadata = paths.join(primary, ".git", "worktrees", "linked")
vim.fn.mkdir(metadata, "p")
vim.fn.mkdir(linked, "p")
vim.fn.writefile({ "gitdir: " .. metadata .. "\r" }, paths.join(linked, ".git"))
vim.fn.writefile({ paths.join(linked, ".git") .. "\r" }, paths.join(metadata, "gitdir"))
local resolved, err = require("core.git.worktrees").safe_primary(linked)
check(resolved == vim.uv.fs_realpath(primary), "linked checkout should resolve the native primary: " .. tostring(err))
check(
  require("core.workspace_security").is_git_editor_artifact(paths.join(metadata, "COMMIT_EDITMSG"), linked),
  "CRLF worktree metadata should identify the linked commit message"
)
vim.fn.delete(fixture, "rf")

local session_test = require("core.workspace_session")._test
check(
  session_test.normalized_path_within("C:/Work/Repo/src/app.lua", "c:/work/repo", true),
  "Windows workspace containment should ignore path case"
)
check(
  session_test.normalized_path_within("C:/project/file.lua", "c:/", true),
  "Windows drive-root workspaces should contain their descendants"
)
check(
  session_test.normalized_path_within("//SERVER/Share/repo/a.lua", "//server/share/repo", true),
  "Windows UNC workspace containment should ignore path case"
)
check(
  not session_test.normalized_path_within("C:/work/repository/a.lua", "C:/work/repo", true),
  "Windows workspace containment should reject sibling prefixes"
)
check(
  session_test.paths_equal("C:\\Work\\Repo", "c:/work/repo", true),
  "Windows root identity should normalize case and separators"
)
check(
  not session_test.safe_relative("\\Windows\\system.ini", true),
  "rooted Windows paths should be rejected from session JSON"
)
check(
  not session_test.safe_relative("C:relative.lua", true),
  "drive-relative Windows paths should be rejected from session JSON"
)
check(
  not session_test.safe_relative("file.lua:stream", true),
  "NTFS alternate streams should be rejected from session JSON"
)
check(
  session_test.safe_relative("packages/app/init.lua", true),
  "ordinary relative workspace paths should remain valid"
)

if vim.fn.has("win32") == 1 then
  local terminal_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(terminal_buf)
  local job = vim.fn.jobstart(vim.o.shell, { term = true })
  check(job > 0, "native Windows integration should start the configured shell")

  local state = "inspection-unavailable"
  vim.wait(5000, function()
    state = close_guard.inspect_terminal_job(job)
    return state ~= "inspection-unavailable"
  end, 200)
  check(state == "idle-shell", "PowerShell/CIM should classify the native interactive shell as idle")

  pcall(vim.fn.jobstop, job)
  pcall(vim.fn.jobwait, { job }, 1000)
  if vim.api.nvim_buf_is_valid(terminal_buf) then vim.api.nvim_buf_delete(terminal_buf, { force = true }) end
end

if #failures > 0 then
  io.stderr:write(
    ("Native Windows regression test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Native Windows regression test passed: %d assertions"):format(assertions))
