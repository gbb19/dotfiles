local security = require("core.workspace_security")
local terminal = require("plugins.snacks.terminal")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local source_buf = vim.api.nvim_get_current_buf()
local source_name = vim.api.nvim_buf_get_name(source_buf)
local source_cwd = vim.fn.getcwd()
local source_root = security.root
local temp_root = ("/tmp/nvim-workspace-boundary-%d-%d"):format(vim.fn.getpid(), vim.uv.hrtime())
local target = vim.fs.joinpath(temp_root, "external project", "notes.lua")
local target_root = vim.fs.dirname(target)
vim.fn.mkdir(vim.fs.joinpath(target_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(target_root, ".git", "HEAD"))
vim.fn.writefile({ "return 'isolated'" }, target)
target_root = vim.uv.fs_realpath(target_root)
target = vim.uv.fs_realpath(target)

local original_open_nvim = terminal.open_nvim
local nested_call = nil
local ok, err = xpcall(function()
  terminal.open_nvim = function(path, root) nested_call = { path = path, root = root } end

  -- Config/plugin-owned runtime files are managed artifacts, not workspace
  -- transitions. Database results themselves are now in-memory nofile buffers.
  local runtime_result = vim.fn.tempname() .. ".preview"
  vim.fn.writefile({ "id | name", "1  | Ada" }, runtime_result)
  vim.cmd.pedit(vim.fn.fnameescape(runtime_result))
  local runtime_buf = vim.fn.bufnr(runtime_result)
  check(runtime_buf >= 0, "a process runtime result should open in the current Neovim")
  check(
    vim.b[runtime_buf].workspace_security_quarantined ~= true,
    "a process runtime result should not be quarantined as an external workspace"
  )
  vim.wait(50)
  check(nested_call == nil, "a process runtime result must not launch nested Neovim")
  pcall(vim.cmd, "pclose")
  pcall(vim.api.nvim_buf_delete, runtime_buf, { force = true })
  vim.fn.delete(runtime_result)

  local primary = vim.fs.joinpath(temp_root, "primary")
  local worktree = vim.fs.joinpath(temp_root, "linked")
  local gitdir = vim.fs.joinpath(primary, ".git", "worktrees", "test")
  local dotgit = vim.fs.joinpath(worktree, ".git")
  local commit_message = vim.fs.joinpath(gitdir, "COMMIT_EDITMSG")
  vim.fn.mkdir(gitdir, "p")
  vim.fn.mkdir(worktree, "p")
  vim.fn.writefile({ "gitdir: " .. gitdir }, dotgit)
  vim.fn.writefile({ dotgit }, vim.fs.joinpath(gitdir, "gitdir"))
  vim.fn.writefile({ "Generated commit message" }, commit_message)

  security.root = vim.uv.fs_realpath(worktree)
  require("core.workspace_tabs").initialize(security.root, {
    workspace_for_path = security.workspace_for_path,
    set_tab_dir = security.set_tab_dir,
  })
  nested_call = nil
  vim.cmd.edit(vim.fn.fnameescape(commit_message))
  local commit_buf = vim.fn.bufnr(commit_message)
  check(commit_buf >= 0, "the linked-worktree commit message should open in the current Neovim")
  check(
    vim.b[commit_buf].workspace_security_git_editor_artifact == true,
    "the linked-worktree commit message should be marked as a protected editor artifact"
  )
  check(not vim.bo[commit_buf].modeline, "the external commit message must not process modelines")
  check(vim.b[commit_buf].editorconfig == false, "the external commit message must not process EditorConfig")
  check(vim.bo[commit_buf].buftype == "", "the commit message must remain a writable file buffer")
  check(not security.is_buffer_allowed(commit_buf), "project tooling must reject the external commit message")
  vim.api.nvim_buf_set_lines(commit_buf, 0, -1, false, { "Edited commit message" })
  vim.cmd.write()
  check(
    vim.fn.readfile(commit_message)[1] == "Edited commit message",
    "the protected commit message should still be writable for Git"
  )
  vim.wait(50)
  check(nested_call == nil, "the linked-worktree commit message must not launch nested Neovim")
  pcall(vim.api.nvim_buf_delete, commit_buf, { force = true })
  security.root = source_root
  require("core.workspace_tabs").initialize(source_root, {
    workspace_for_path = security.workspace_for_path,
    set_tab_dir = security.set_tab_dir,
  })

  vim.cmd.edit(vim.fn.fnameescape(target))
  local quarantined_buf = vim.fn.bufnr(target)
  check(quarantined_buf >= 0, "external file should briefly have a quarantine buffer")
  check(
    vim.b[quarantined_buf].workspace_security_quarantined == true,
    "external buffer should be quarantined before other tooling can use it"
  )
  check(not vim.bo[quarantined_buf].buflisted, "external quarantine should never enter the outer buffer list")
  check(vim.bo[quarantined_buf].buftype == "nofile", "external quarantine should not remain a file buffer")

  check(vim.wait(1000, function() return nested_call ~= nil end), "nested Neovim should be scheduled after the read")
  check(nested_call.path == target, "nested Neovim should receive the canonical external path")
  check(nested_call.root == target_root, "nested Neovim should use the external workspace root")
  check(vim.fn.getcwd() == source_cwd, "opening an external workspace must preserve the outer cwd")
  check(security.root == source_root, "opening an external workspace must preserve the outer trust identity")
  check(
    not vim.api.nvim_buf_is_valid(quarantined_buf),
    "the external quarantine should be deleted from the outer process"
  )
  check(vim.api.nvim_get_current_buf() == source_buf, "the outer window should return to its original buffer")
  check(vim.api.nvim_buf_get_name(source_buf) == source_name, "the outer buffer should remain unchanged")

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    check(
      vim.api.nvim_buf_get_name(bufnr) ~= target,
      "the external path must not remain in the outer process or its workspace session"
    )
  end

  local new_target = vim.fs.joinpath(target_root, "new note.lua")
  nested_call = nil
  vim.cmd.edit(vim.fn.fnameescape(new_target))
  local new_quarantine = vim.fn.bufnr(new_target)
  check(new_quarantine >= 0, "a new external file should briefly have a quarantine buffer")
  check(
    vim.b[new_quarantine].workspace_security_quarantined == true,
    "a new external file should be quarantined before filetype tooling"
  )
  check(vim.wait(1000, function() return nested_call ~= nil end), "new external files should open in nested Neovim")
  check(nested_call.path == new_target, "nested Neovim should retain a new file's canonical path")
  check(nested_call.root == target_root, "a new file should inherit the nearest external Git root")
  check(not vim.api.nvim_buf_is_valid(new_quarantine), "a new external buffer should be removed from the outer process")
  check(vim.api.nvim_get_current_buf() == source_buf, "the outer window should also survive a new external file")
end, debug.traceback)

terminal.open_nvim = original_open_nvim
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Workspace boundary test passed: %d assertions"):format(assertions))
