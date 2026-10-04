local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local session = require("core.workspace_session")
local pins = require("plugins.bufferline.pins")
local assertions = 0
local is_windows = vim.fn.has("win32") == 1

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function normal_windows(tabpage)
  return vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
    vim.api.nvim_tabpage_list_wins(tabpage or 0)
  )
end

local function leaf_paths(node, paths)
  paths = paths or {}
  if node.kind == "leaf" then
    paths[#paths + 1] = node.path
  else
    for _, child in ipairs(node.children) do
      leaf_paths(child, paths)
    end
  end
  return paths
end

local function first_leaf(node)
  while node.kind ~= "leaf" do
    node = node.children[1]
  end
  return node
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local temp_root = vim.fn.tempname()
local target_root = vim.fs.joinpath(temp_root, "session-worktree")
local target_cwd = vim.fs.joinpath(target_root, "packages", "app")
local state_directory = vim.fs.joinpath(temp_root, "sessions")
vim.fn.mkdir(vim.fs.joinpath(target_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(target_root, ".git", "HEAD"))
vim.fn.mkdir(target_cwd, "p")
for _, name in ipairs({ "a.lua", "b.lua", "c.lua", "d.lua" }) do
  local lines = {}
  for index = 1, 40 do
    lines[index] = ("-- %s line %d"):format(name, index)
  end
  vim.fn.writefile(lines, vim.fs.joinpath(target_root, name))
end
target_root = vim.uv.fs_realpath(target_root)
target_cwd = vim.uv.fs_realpath(target_cwd)
session.setup({ directory = state_directory })

local target_tab
local ok, err = xpcall(function()
  local primary_root = tabs.owner_root
  local candidate_file = vim.uv.fs_realpath(vim.fs.joinpath(vim.fn.stdpath("config"), "init.lua"))
  if not candidate_file or not candidate_file:find(primary_root, 1, true) then
    candidate_file = vim.uv.fs_realpath("init.lua")
  end
  local primary_file = candidate_file
  vim.cmd("edit " .. vim.fn.fnameescape(primary_file))
  vim.api.nvim_win_set_cursor(0, { 17, 2 })
  local primary_tabs = vim.api.nvim_list_tabpages()
  local primary_saved, primary_save_error = session.save({ quiet = true })
  check(primary_saved, "the launch workspace should use the same session store: " .. tostring(primary_save_error))
  check(vim.uv.fs_stat(session._state_path(primary_root)) ~= nil, "the primary root should have its own hashed session")
  vim.cmd("enew")
  vim.b.workspace_security_root = primary_root
  local primary_restored, primary_restore_error = session.restore({ quiet = true })
  check(
    primary_restored,
    "the launch workspace should restore into its existing tab: " .. tostring(primary_restore_error)
  )
  check(vim.deep_equal(vim.api.nvim_list_tabpages(), primary_tabs), "primary restore must not create another tab")
  check(vim.api.nvim_buf_get_name(0) == primary_file, "primary restore should recover its saved file")
  check(vim.api.nvim_win_get_cursor(0)[1] == 17, "primary restore should recover its cursor")
  local owner_buffer = vim.api.nvim_get_current_buf()
  local owner_name = vim.api.nvim_buf_get_name(owner_buffer)

  local admitted, admit_error = security.admit_root(target_root, { once = true })
  check(admitted, "the session worktree should be admitted: " .. tostring(admit_error))
  local opened, open_error
  opened, open_error, target_tab = tabs.open(target_root, target_cwd, { dashboard = false })
  check(opened and target_tab ~= nil, "the session worktree tab should open: " .. tostring(open_error))

  vim.cmd("edit " .. vim.fn.fnameescape(vim.fs.joinpath(target_root, "a.lua")))
  vim.api.nvim_win_set_cursor(0, { 12, 3 })
  vim.cmd("vsplit " .. vim.fn.fnameescape(vim.fs.joinpath(target_root, "b.lua")))
  vim.api.nvim_win_set_cursor(0, { 18, 2 })
  vim.cmd("split " .. vim.fn.fnameescape(vim.fs.joinpath(target_root, "c.lua")))
  vim.api.nvim_win_set_cursor(0, { 24, 4 })
  local active_path = vim.api.nvim_buf_get_name(0)
  local hidden_path = vim.uv.fs_realpath(vim.fs.joinpath(target_root, "d.lua"))
  local hidden_buf = vim.fn.bufadd(hidden_path)
  vim.fn.bufload(hidden_buf)
  vim.bo[hidden_buf].buflisted = true
  vim.b[hidden_buf].workspace_security_root = target_root
  check(pins.set(hidden_buf, true), "the hidden-buffer fixture should be pinnable")
  check(pins.is_pinned(hidden_buf), "the hidden-buffer fixture should start pinned")
  check(#vim.fn.win_findbuf(hidden_buf) == 0, "the hidden-buffer fixture should not occupy a window")
  check(security.set_tab_dir(target_cwd, target_root), "the session should preserve a tab-local subdirectory")

  local git_artifact_path = vim.fs.joinpath(target_root, ".git", "COMMIT_EDITMSG")
  vim.fn.writefile({ "temporary commit message" }, git_artifact_path)
  local git_artifact_buf = vim.fn.bufadd(git_artifact_path)
  vim.fn.bufload(git_artifact_buf)
  vim.bo[git_artifact_buf].buflisted = true
  vim.b[git_artifact_buf].workspace_security_root = target_root

  local saved, save_error = session.save({ quiet = true })
  check(saved, "a file layout should save: " .. tostring(save_error))
  local state_path = session._state_path(target_root)
  local state_stat = vim.uv.fs_stat(state_path)
  check(state_stat and state_stat.type == "file", "save should create one hashed state file")
  if is_windows then
    check(
      vim.fs.dirname(state_path) == vim.fs.normalize(state_directory),
      "Windows state should remain below the user-scoped session directory"
    )
  else
    check(state_stat.mode % 512 == 384, "the state file should be private (0600)")
  end
  local encoded = table.concat(vim.fn.readfile(state_path, "b"), "\n")
  local decoded = vim.json.decode(encoded)
  check(decoded.version == 3 and decoded.root == target_root, "state should bind its schema to the canonical root")
  check(decoded.cwd == "packages/app", "state should store cwd relative to the worktree")
  check(decoded.layout.kind == "row", "state should preserve the outer vertical split")
  check(decoded.layout.children[2].kind == "col", "state should preserve the nested horizontal split")
  local paths = leaf_paths(decoded.layout)
  table.sort(paths)
  check(vim.deep_equal(paths, { "a.lua", "b.lua", "c.lua" }), "state leaves should contain only relative file paths")
  local buffer_paths = vim.deepcopy(decoded.buffers)
  table.sort(buffer_paths)
  check(
    vim.deep_equal(buffer_paths, { "a.lua", "b.lua", "c.lua", "d.lua" }),
    "state should include visible and hidden listed workspace buffers"
  )
  check(not vim.tbl_contains(decoded.buffers, ".git/COMMIT_EDITMSG"), "state should exclude Git editor artifacts")
  check(vim.deep_equal(decoded.pinned, { "d.lua" }), "state should persist pinned buffers by relative path")
  check(
    first_leaf(decoded.layout).width == nil and first_leaf(decoded.layout).height == nil,
    "state should not persist UI-specific absolute window dimensions"
  )
  check(not encoded:find("%-%- a%.lua line"), "state must not persist file contents")

  local tabs_before = vim.api.nvim_list_tabpages()
  check(pins.delete(hidden_buf, { force = true }), "deleting a pinned buffer should clean its runtime pin safely")
  local stale_pin_buf = vim.fn.bufnr(vim.fs.joinpath(target_root, "a.lua"))
  check(pins.set(stale_pin_buf, true), "the stale pin fixture should be pinnable")
  vim.cmd("only")
  vim.cmd("enew")
  vim.b.workspace_security_root = target_root
  local before_empty_save = table.concat(vim.fn.readfile(state_path, "b"), "\n")
  local empty_saved, empty_detail = session.save({ quiet = true })
  check(empty_saved and empty_detail == "empty", "an empty tab should be a successful no-op")
  check(
    table.concat(vim.fn.readfile(state_path, "b"), "\n") == before_empty_save,
    "an empty tab must not overwrite its last useful snapshot"
  )

  local restored, restore_error = session.restore({ quiet = true })
  check(restored, "the saved worktree layout should restore: " .. tostring(restore_error))
  check(vim.deep_equal(vim.api.nvim_list_tabpages(), tabs_before), "restore must not create, close, or reorder tabs")
  check(vim.api.nvim_get_current_tabpage() == target_tab, "restore should remain in the current worktree tab")
  check(#normal_windows(target_tab) == 3, "restore should recreate all saved editor windows")
  check(
    vim.fn.winlayout()[1] == "row" and vim.fn.winlayout()[2][2][1] == "col",
    "restore should recreate nested split topology"
  )
  check(vim.api.nvim_buf_get_name(0) == active_path, "restore should focus the saved active file")
  check(vim.api.nvim_win_get_cursor(0)[1] == 24, "restore should recover the active window cursor")
  check(vim.fn.getcwd() == target_cwd, "restore should recover the tab-local cwd")
  check(vim.o.laststatus == 3 and vim.o.cmdheight == 0, "restore should preserve the global lualine/footer layout")
  local restored_hidden = vim.fn.bufnr(hidden_path)
  check(
    restored_hidden >= 0
      and vim.api.nvim_buf_is_valid(restored_hidden)
      and vim.api.nvim_buf_is_loaded(restored_hidden)
      and vim.bo[restored_hidden].buflisted,
    "restore should reload hidden listed buffers"
  )
  check(#vim.fn.win_findbuf(restored_hidden) == 0, "restored hidden buffers should not alter the saved split layout")
  check(pins.is_pinned(restored_hidden), "restore should recover a hidden buffer's pinned state")
  check(not pins.is_pinned(stale_pin_buf), "restore should remove a stale pin absent from the saved workspace state")
  local buffer_filter = require("bufferline.config").get().options.custom_filter
  check(buffer_filter(restored_hidden), "restored hidden buffers should be eligible for the workspace Bufferline")

  vim.api.nvim_set_current_tabpage(original_tab)
  check(vim.api.nvim_buf_get_name(owner_buffer) == owner_name, "restore must not replace another tab's buffer")
  vim.api.nvim_set_current_tabpage(target_tab)

  local window_count = #normal_windows(target_tab)
  vim.bo.modified = true
  local modified_restore, modified_error = session.restore({ quiet = true })
  check(
    not modified_restore and modified_error:find("modified buffer", 1, true),
    "restore should refuse modified worktree buffers"
  )
  check(#normal_windows(target_tab) == window_count, "a blocked restore must leave the current layout intact")
  vim.bo.modified = false

  local editor_buf = vim.api.nvim_get_current_buf()
  local terminal_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(terminal_buf)
  local terminal_command
  if is_windows then
    local powershell = vim.fn.executable("pwsh") == 1 and "pwsh" or "powershell"
    terminal_command = { powershell, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", "Start-Sleep 10" }
  else
    terminal_command = { vim.o.shell, "-c", "sleep 10 & wait" }
  end
  local terminal_job = vim.fn.jobstart(terminal_command, { term = true, cwd = target_root })
  check(terminal_job > 0, "the active-terminal fixture should start")
  vim.b[terminal_buf].snacks_terminal = { cwd = target_root }
  local active_restore, active_error = session.restore({ quiet = true })
  local terminal_status = vim.fn.jobwait({ terminal_job }, 0)[1]
  local terminal_info_ok, terminal_info = pcall(vim.fn.jobinfo, terminal_job)
  local terminal_diagnostic = vim.inspect({
    restore = active_restore,
    error = active_error,
    job_status = terminal_status,
    job_info = terminal_info_ok and terminal_info or tostring(terminal_info),
    buffer_root = tabs.buffer_root(terminal_buf),
    cwd = vim.b[terminal_buf].snacks_terminal.cwd,
  })
  check(
    not active_restore and type(active_error) == "string" and active_error:find("terminal", 1, true),
    "restore should refuse an active worktree terminal command (" .. terminal_diagnostic .. ")"
  )
  check(#normal_windows(target_tab) == window_count, "an active-process refusal must leave the layout intact")
  pcall(vim.fn.jobstop, terminal_job)
  pcall(vim.fn.jobwait, { terminal_job }, 1000)
  vim.api.nvim_set_current_buf(editor_buf)
  if vim.api.nvim_buf_is_valid(terminal_buf) then vim.api.nvim_buf_delete(terminal_buf, { force = true }) end

  local valid_state = vim.json.decode(before_empty_save)
  local partial = vim.deepcopy(valid_state)
  first_leaf(partial.layout).path = "missing-from-branch.lua"
  for index, path in ipairs(partial.buffers) do
    if path == "a.lua" then partial.buffers[index] = "missing-from-branch.lua" end
  end
  partial.pinned[#partial.pinned + 1] = "missing-from-branch.lua"
  partial.cwd = "missing-branch-directory"
  vim.fn.writefile({ vim.json.encode(partial) }, state_path, "b")
  local partial_restored, partial_detail = session.restore({ quiet = true })
  check(partial_restored and partial_detail == "partial", "branch drift should partially restore available files")
  check(#normal_windows(target_tab) == 2, "a missing layout leaf should be removed and its parent split collapsed")
  check(vim.fn.winlayout()[1] == "col", "partial restore should collapse the surviving nested layout")
  check(vim.fn.getcwd() == target_root, "a missing saved cwd should fall back to the workspace root")
  check(pins.is_pinned(restored_hidden), "an available pinned buffer should survive a partial restore")
  check(
    vim.fn.bufnr(vim.fs.joinpath(target_root, "missing-from-branch.lua")) < 0,
    "partial restore must not create a buffer for a file missing from the current branch"
  )

  local missing_layout = vim.deepcopy(valid_state)
  missing_layout.layout = {
    kind = "leaf",
    path = "missing-from-branch.lua",
    view = vim.deepcopy(first_leaf(valid_state.layout).view),
    active = true,
  }
  missing_layout.buffers = { "missing-from-branch.lua", "b.lua", "d.lua" }
  missing_layout.pinned = { "d.lua" }
  vim.fn.writefile({ vim.json.encode(missing_layout) }, state_path, "b")
  pcall(vim.cmd, "only")
  vim.cmd("enew")
  vim.b.workspace_security_root = target_root
  local missing_layout_restored, missing_layout_detail = session.restore({ quiet = true })
  check(
    missing_layout_restored and missing_layout_detail == "partial",
    "missing layout should fall back to surviving buffers: " .. tostring(missing_layout_detail)
  )
  check(#normal_windows(target_tab) == 1, "missing layout fallback should result in a single editor window")
  check(
    vim.api.nvim_buf_get_name(0) == vim.uv.fs_realpath(vim.fs.joinpath(target_root, "d.lua")),
    "missing layout should prioritize focusing the surviving pinned buffer"
  )

  missing_layout.pinned = {}
  vim.fn.writefile({ vim.json.encode(missing_layout) }, state_path, "b")
  pcall(vim.cmd, "only")
  vim.cmd("enew")
  vim.b.workspace_security_root = target_root
  local unpinned_fallback_restored, unpinned_fallback_detail = session.restore({ quiet = true })
  check(
    unpinned_fallback_restored and unpinned_fallback_detail == "partial",
    "missing layout without pins should fall back to the first listed buffer"
  )
  check(
    vim.api.nvim_buf_get_name(0) == vim.uv.fs_realpath(vim.fs.joinpath(target_root, "b.lua")),
    "missing layout without pins should focus the first surviving listed buffer"
  )

  local stale = vim.deepcopy(valid_state)
  stale.cwd = "missing-branch-directory"
  stale.buffers = { "missing-from-branch.lua" }
  stale.pinned = { "missing-from-branch.lua" }
  stale.layout = {
    kind = "leaf",
    path = "missing-from-branch.lua",
    view = vim.deepcopy(first_leaf(valid_state.layout).view),
    active = true,
  }
  vim.fn.writefile({ vim.json.encode(stale) }, state_path, "b")
  local stale_layout = vim.deepcopy(vim.fn.winlayout())
  local stale_buffer = vim.api.nvim_get_current_buf()
  local stale_cwd = vim.fn.getcwd()
  local stale_restored, stale_detail = session.restore({ quiet = true })
  check(stale_restored and stale_detail == "stale", "an entirely stale session should be a safe no-op")
  check(
    vim.deep_equal(vim.fn.winlayout(), stale_layout),
    "an entirely stale session should preserve the current layout"
  )
  check(vim.api.nvim_get_current_buf() == stale_buffer, "an entirely stale session should preserve the current buffer")
  check(vim.fn.getcwd() == stale_cwd, "an entirely stale session should preserve the current cwd")
  vim.fn.writefile({ before_empty_save }, state_path, "b")
  check(session.restore({ quiet = true }), "the original session should remain restorable after branch drift")
  check(
    #normal_windows(target_tab) == window_count,
    "restoring the original session should recover its complete layout"
  )

  local tampered = vim.deepcopy(valid_state)
  tampered.root = original_cwd
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local wrong_root = session.restore({ quiet = true })
  check(
    not wrong_root and #normal_windows(target_tab) == window_count,
    "a mismatched root should fail before UI mutation"
  )

  if is_windows then
    tampered = vim.deepcopy(valid_state)
    tampered.root = target_root:lower()
    vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
    local case_restored, case_error = session.restore({ quiet = true })
    check(case_restored, "Windows root identity should be case-insensitive: " .. tostring(case_error))
  end

  tampered = vim.deepcopy(valid_state)
  first_leaf(tampered.layout).path = "../outside.lua"
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local traversal = session.restore({ quiet = true })
  check(
    not traversal and #normal_windows(target_tab) == window_count,
    "a traversal path should fail before UI mutation"
  )

  tampered = vim.deepcopy(valid_state)
  tampered.buffers[1] = "../outside.lua"
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local buffer_traversal = session.restore({ quiet = true })
  check(not buffer_traversal, "a traversal path in the hidden buffer list should fail before UI mutation")

  tampered = vim.deepcopy(valid_state)
  tampered.pinned[1] = "../outside.lua"
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local pinned_traversal = session.restore({ quiet = true })
  check(not pinned_traversal, "a traversal path in the pinned buffer list should fail before UI mutation")

  tampered = vim.deepcopy(valid_state)
  tampered.pinned[1] = "a.lua"
  tampered.buffers = { "b.lua", "c.lua", "d.lua" }
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local orphan_pin = session.restore({ quiet = true })
  check(not orphan_pin, "a pin outside the saved buffer list should fail before UI mutation")

  local outside = vim.fs.joinpath(temp_root, "outside")
  vim.fn.mkdir(outside, "p")
  vim.fn.writefile({ "return 'outside'" }, vim.fs.joinpath(outside, "escape.lua"))
  local link = vim.fs.joinpath(target_root, "escape")
  check(
    vim.uv.fs_symlink(outside, link, { dir = true, junction = is_windows }) ~= nil,
    "the escape-path fixture should create a directory link"
  )
  tampered = vim.deepcopy(valid_state)
  tampered.cwd = "escape"
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local escaped_cwd = session.restore({ quiet = true })
  check(not escaped_cwd, "an existing cwd symlink escaping the root should remain unsafe")
  tampered = vim.deepcopy(valid_state)
  first_leaf(tampered.layout).path = "escape/escape.lua"
  vim.fn.writefile({ vim.json.encode(tampered) }, state_path, "b")
  local escaped = session.restore({ quiet = true })
  check(not escaped and #normal_windows(target_tab) == window_count, "a link escaping the root should be rejected")

  local legacy = vim.deepcopy(valid_state)
  legacy.version = 2
  legacy.pinned = nil
  check(pins.set(stale_pin_buf, true), "the legacy compatibility pin fixture should be pinnable")
  vim.fn.writefile({ vim.json.encode(legacy) }, state_path, "b")
  check(session.restore({ quiet = true }), "version 2 buffer-list sessions should remain restorable")
  check(pins.is_pinned(stale_pin_buf), "version 2 restore should leave process-local pin state unchanged")
  check(pins.set(stale_pin_buf, false), "the legacy compatibility pin fixture should be removable")

  legacy.version = 1
  legacy.buffers = nil
  vim.fn.writefile({ vim.json.encode(legacy) }, state_path, "b")
  check(session.restore({ quiet = true }), "version 1 layout-only sessions should remain restorable")

  vim.fn.writefile({ before_empty_save }, state_path, "b")
  check(session.restore({ quiet = true }), "a valid state should still restore after rejected tampering")
  local original_is_trusted = security.is_trusted
  security.is_trusted = function() return false end
  local saved_untrusted, untrusted_reason = session.save({ quiet = true })
  check(
    saved_untrusted and untrusted_reason == "untrusted",
    "quiet session save in an untrusted workspace should succeed as no-op"
  )
  local manual_saved, manual_reason = session.save()
  check(
    not manual_saved and manual_reason == "the current workspace is not trusted",
    "explicit session save in an untrusted workspace should notify failure"
  )
  security.is_trusted = original_is_trusted
  check(session.save_all({ quiet = true }), "all open workspace tabs should save independently")
  check(
    vim.uv.fs_stat(session._state_path(primary_root)) and vim.uv.fs_stat(session._state_path(target_root)),
    "save-all should retain one state file per canonical workspace root"
  )
end, debug.traceback)

if target_tab and vim.api.nvim_tabpage_is_valid(target_tab) then
  vim.api.nvim_set_current_tabpage(target_tab)
  pcall(vim.cmd, "tabclose!")
end
if vim.api.nvim_tabpage_is_valid(original_tab) then vim.api.nvim_set_current_tabpage(original_tab) end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Workspace session tests passed: %d assertions"):format(assertions))
