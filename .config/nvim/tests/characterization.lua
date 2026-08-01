local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then
    failures[#failures + 1] = message
  end
end

local function keymap(mode, lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
    if map.lhs == lhs then
      return map
    end
  end
end

local function has_autocmd_group(name)
  for _, autocmd in ipairs(vim.api.nvim_get_autocmds({})) do
    if autocmd.group_name == name then
      return true
    end
  end
  return false
end

local expected_keymaps = {
  { "n", " ff", "Find Files (Resume; [count]=new search)" },
  { "n", " fF", "Find Files (Fresh Search)" },
  { "n", " fg", "Live Grep (Resume; [count]=edit filters)" },
  { "n", " fG", "Live Grep (Fresh Search)" },
  { "n", " fb", "Find Buffers (Pinned First + MRU)" },
  { "n", " ft", "Select Colorscheme / Themes" },
  { "n", " fr", "Recent Files" },
  { "n", " fh", "Help Tags" },
  { "n", " gc", "Git Branches (Checkout or Switch Worktree)" },
  { "n", " gw", "Git Worktrees" },
  { "n", " cd", "Search Diagnostics (Current File)" },
  { "n", " cD", "Search Diagnostics (Workspace)" },
  { "n", " gD", "Open Git Diffview" },
  { "n", " yp", "Copy Relative File Path" },
  { "n", " br", "Rename Buffer/File" },
  { "n", " kb", "Kulala: Open Scratchpad" },
  { "n", "[t", "Previous Tab" },
  { "n", "]t", "Next Tab" },
  { "n", " tq", "Close Worktree Tab" },
}

for _, expected in ipairs(expected_keymaps) do
  local map = keymap(expected[1], expected[2])
  check(map ~= nil, ("missing keymap %s"):format(expected[2]))
  check(map and map.desc == expected[3], ("changed description for %s"):format(expected[2]))
end

local bufferline_loaded, bufferline_error = pcall(require, "plugins.bufferline")
check(bufferline_loaded, "bufferline navigation guard failed to load: " .. tostring(bufferline_error))
check(
  require("bufferline.config").get().options.show_tab_indicators == true,
  "Bufferline should show native tab indicators when multiple workspace tabs are open"
)
local source_for_result = vim.api.nvim_create_buf(true, false)
vim.b[source_for_result].workspace_security_root = require("core.workspace_tabs").root()
vim.cmd("tabnew")
local locked_result = vim.api.nvim_get_current_buf()
vim.bo[locked_result].filetype = "kulala_result"
vim.b[locked_result].kulala_source_buf = source_for_result
vim.wo.winfixbuf = false
local locked_result_win = vim.api.nvim_get_current_win()
local toggle_buffer = keymap("n", "  ")
check(toggle_buffer and type(toggle_buffer.callback) == "function", "buffer toggle should use a guarded Lua callback")
if toggle_buffer and type(toggle_buffer.callback) == "function" then toggle_buffer.callback() end
check(
  vim.api.nvim_get_current_buf() == source_for_result,
  "buffer toggle should route by result ownership even when winfixbuf was temporarily unset"
)
check(
  vim.api.nvim_win_get_buf(locked_result_win) == locked_result and vim.wo[locked_result_win].winfixbuf,
  "routing buffer navigation must preserve the locked result pane"
)
local editor_win = vim.api.nvim_get_current_win()
local pane_count = #vim.api.nvim_tabpage_list_wins(0)
vim.wo[editor_win].winfixbuf = true
local left_mouse_command = require("bufferline.config").get().options.left_mouse_command
check(type(left_mouse_command) == "function", "bufferline click should use the guarded buffer switch")
vim.api.nvim_set_current_win(locked_result_win)
if type(left_mouse_command) == "function" then left_mouse_command(source_for_result) end
check(vim.api.nvim_get_current_win() == editor_win, "clicking the result source should reuse its existing editor pane")
check(
  #vim.api.nvim_tabpage_list_wins(0) == pane_count,
  "clicking the result source must not create a third pane"
)
check(not vim.wo[editor_win].winfixbuf, "the reused source editor pane should be unlocked")
check(
  vim.api.nvim_win_get_buf(locked_result_win) == locked_result and vim.wo[locked_result_win].winfixbuf,
  "clicking the result source must preserve the original result pane"
)

local click_target = vim.api.nvim_create_buf(true, false)
vim.b[click_target].workspace_security_root = require("core.workspace_tabs").root()
vim.api.nvim_set_current_win(locked_result_win)
vim.wo[locked_result_win].winfixbuf = false
if type(left_mouse_command) == "function" then left_mouse_command(click_target) end
check(vim.api.nvim_get_current_buf() == click_target, "bufferline click should change the normal editor buffer")
check(
  vim.api.nvim_win_get_buf(locked_result_win) == locked_result and vim.wo[locked_result_win].winfixbuf,
  "bufferline click must not replace the result pane when its lock was temporarily unset"
)
local delete_buffer = keymap("n", " bd")
check(delete_buffer and type(delete_buffer.callback) == "function", "buffer deletion should use a Lua callback")
local deleted_without_error, delete_error = pcall(function()
  if delete_buffer and type(delete_buffer.callback) == "function" then delete_buffer.callback() end
end)
check(
  deleted_without_error,
  "deleting the routed editor buffer should not hit result-pane winfixbuf: " .. tostring(delete_error)
)
check(
  not vim.api.nvim_buf_is_loaded(click_target) and not vim.bo[click_target].buflisted,
  "buffer deletion should unload and unlist the routed editor target"
)
check(
  vim.api.nvim_win_get_buf(locked_result_win) == locked_result and vim.wo[locked_result_win].winfixbuf,
  "deleting the routed editor buffer must preserve the original result pane"
)

vim.api.nvim_win_close(vim.api.nvim_get_current_win(), false)
vim.api.nvim_set_current_win(locked_result_win)
vim.wo[locked_result_win].winfixbuf = false

local find_buffers = keymap("n", " fb")
check(find_buffers and type(find_buffers.callback) == "function", "buffer picker should use a guarded Lua callback")
local original_picker = Snacks.picker
local picker_calls = 0
Snacks.picker = function() picker_calls = picker_calls + 1 end
if find_buffers and type(find_buffers.callback) == "function" then find_buffers.callback() end
Snacks.picker = original_picker
check(picker_calls == 1, "buffer picker should open after routing to the normal editor pane")
check(vim.api.nvim_get_current_buf() == source_for_result, "buffer picker should run from the restored source buffer")
check(
  vim.api.nvim_win_get_buf(locked_result_win) == locked_result and vim.wo[locked_result_win].winfixbuf,
  "buffer picker routing must not replace or unlock the result pane"
)
vim.wo[locked_result_win].winfixbuf = false
vim.cmd("tabclose!")
if vim.api.nvim_buf_is_valid(click_target) then vim.api.nvim_buf_delete(click_target, { force = true }) end
vim.api.nvim_buf_delete(source_for_result, { force = true })

-- Deleting the final buffer in one worktree tab must not reveal a listed
-- buffer owned by another worktree tab through Snacks' global MRU fallback.
local workspace_tabs = require("core.workspace_tabs")
local original_tab = vim.api.nvim_get_current_tabpage()
local original_buf = vim.api.nvim_get_current_buf()
local owner_root = workspace_tabs.root(original_tab)
local owner_buf = vim.api.nvim_create_buf(true, false)
vim.b[owner_buf].workspace_security_root = owner_root
vim.api.nvim_set_current_buf(owner_buf)
vim.cmd("tabnew")
local isolated_tab = vim.api.nvim_get_current_tabpage()
local tab_seed = vim.api.nvim_get_current_buf()
local isolated_root = owner_root .. "-buffer-delete-test"
workspace_tabs.register(isolated_tab, isolated_root, isolated_root)
local isolated_buf = vim.api.nvim_create_buf(true, false)
vim.b[isolated_buf].workspace_security_root = isolated_root
vim.api.nvim_set_current_buf(isolated_buf)
local delete_isolated = keymap("n", " bd")
if delete_isolated and type(delete_isolated.callback) == "function" then delete_isolated.callback() end
local replacement_buf = vim.api.nvim_get_current_buf()
check(
  not vim.bo[isolated_buf].buflisted,
  "deleting the final worktree buffer should remove the requested buffer"
)
check(replacement_buf ~= owner_buf, "deleting the final worktree buffer must not reveal another tab's buffer")
check(
  workspace_tabs.buffer_root(replacement_buf) == isolated_root,
  "the replacement scratch buffer should remain owned by the active worktree tab"
)
vim.cmd("tabclose!")
vim.api.nvim_set_current_buf(original_buf)
for _, bufnr in ipairs({ owner_buf, isolated_buf, replacement_buf, tab_seed }) do
  if vim.api.nvim_buf_is_valid(bufnr) and bufnr ~= original_buf then
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
  end
end

local commands = vim.api.nvim_get_commands({})
for _, command in ipairs({
  "PackUpdate",
  "PackUpdateForce",
  "PackCheck",
  "PackRevert",
  "PackHealth",
  "PackClean",
  "PackLspInstall",
  "LoadEnv",
  "DiffviewOpen",
  "DiffviewFileHistory",
  "GitWorktrees",
  "WorktreeTabClose",
}) do
  check(commands[command] ~= nil, ("missing command :%s"):format(command))
end

for _, group in ipairs({
  "WorkspaceSecurityBuffer",
  "WorkspaceSecurityDirectory",
  "WorkspaceSecurityPrompt",
  "LazyFileTooling",
  "LazyInsertTooling",
  "LazyColorizer",
  "LazyDatabase",
  "LazyMarkdown",
  "LazyKulala",
  "LazyWhichKey",
  "LazySession",
  "AutoReloadFiles",
}) do
  check(has_autocmd_group(group), ("missing autocmd group %s"):format(group))
end

check(Snacks ~= nil, "Snacks global is unavailable")
check(Snacks and Snacks.config.bigfile.enabled == true, "Snacks bigfile is not enabled")
check(Snacks and Snacks.config.picker.enabled == true, "Snacks picker is not enabled")
check(Snacks and Snacks.config.input.enabled == true, "Snacks input is not enabled")
check(package.loaded["plugins.kulala"] == nil, "Kulala should stay unloaded without an HTTP path or scratchpad")
check(package.loaded["kulala"] == nil, "lualine environment component must not eagerly load Kulala")

local clear_pattern
local clear_search
Snacks.config.picker.actions.clear_search({
  input = {
    set = function(_, pattern, search)
      clear_pattern = pattern
      clear_search = search
    end,
  },
})
check(clear_pattern == "", "Snacks clear-search action did not clear the picker pattern")
check(clear_search == "", "Snacks clear-search action did not clear the live search")

local resume = require("plugins.snacks.resume")
check(type(resume.capture) == "function", "configured Snacks resume capture is unavailable")
check(type(resume.resume) == "function", "configured Snacks resume implementation is unavailable")

local previous_files_state = resume.state.files
local cached_items = {
  { file = "one.lua" },
  { file = "two.lua" },
}
resume.capture("files", {
  init_opts = { source = "files" },
  selected = function()
    return {}
  end,
  list = { cursor = 2, top = 1, items = cached_items },
  input = { filter = { pattern = "", search = "" } },
  finder = { items = cached_items },
})
check(resume.state.files ~= nil, "file picker resume state is not recorded")
check(resume.state.files.cursor == 2, "file picker resume cursor is not recorded")
check(resume.state.files.items == cached_items, "file picker items are not cached for instant resume")
resume.state.files = previous_files_state

local previous_live_state = resume.state.live_grep
resume.capture("live_grep", {
  opts = { live = true },
  init_opts = { source = "live_grep", live = true },
  selected = function()
    return {}
  end,
  list = { cursor = 1, top = 1, items = cached_items },
  input = { filter = { pattern = "needle", search = "needle" } },
  finder = { items = cached_items },
})
check(resume.state.live_grep ~= nil, "live picker resume state is not recorded")
check(resume.state.live_grep.items == nil, "live picker results must not be cached")
check(resume.state.live_grep.opts.live == true, "live picker option is not preserved")
resume.state.live_grep = previous_live_state

local session_ok, session_error = pcall(require, "plugins.auto-session")
check(session_ok, "auto-session configuration failed to load: " .. tostring(session_error))
if session_ok then
  local session_config = require("auto-session.config")
  check(
    vim.tbl_contains(session_config.bypass_save_filetypes, "snacks_dashboard"),
    "dashboard should bypass automatic session creation"
  )
  check(
    not vim.tbl_contains(session_config.bypass_save_filetypes, "snacks_picker"),
    "transient buffers must not use bypass_save_filetypes"
  )
  check(
    vim.tbl_contains(session_config.close_filetypes_on_save, "snacks_picker"),
    "transient picker buffers should close before session save"
  )
  check(
    vim.tbl_contains(session_config.close_filetypes_on_save, "kulala_ui"),
    "Kulala response buffers should close before session save"
  )
  check(
    vim.tbl_contains(session_config.close_filetypes_on_save, "kulala_result"),
    "Kulala result history buffers should close before session save"
  )
  check(
    vim.tbl_contains(session_config.close_filetypes_on_save, "kulala_example"),
    "Kulala example viewers should close before session save"
  )
  check(
    vim.tbl_contains(session_config.close_filetypes_on_save, "kulala_ws_input"),
    "Kulala websocket input buffers should close before session save"
  )
end

local git_branches = require("core.git.branches")
local local_branches = git_branches.parse_local({
  "* main    abc1234 [origin/main: ahead 2, behind 1] current",
  "  feature def5678 [origin/feature: gone] old",
  "  remotes/origin/HEAD -> origin/main",
  "* (HEAD detached at origin/feature) def5678 detached",
}, "/repo")
check(#local_branches == 2, "local Git branch parsing changed")
check(local_branches[1].branch == "main", "current Git branch name parsing changed")
check(local_branches[1].current == true, "current Git branch marker parsing changed")
check(local_branches[1].ahead == 2, "Git ahead count parsing changed")
check(local_branches[1].behind == 1, "Git behind count parsing changed")
check(local_branches[1].cwd == "/repo", "Git branch root propagation changed")
check(local_branches[2].gone == true, "gone Git branch parsing changed")

local remote_branches = git_branches.parse_remote({
  "  origin/HEAD -> origin/main",
  "  origin/main",
  "  origin/feature",
}, "/repo")
check(#remote_branches == 2, "remote Git branch parsing changed")
check(remote_branches[1].branch == "origin/main", "remote Git branch order changed")
check(remote_branches[1].is_remote == true, "remote Git branch marker changed")

git_branches.attach_worktrees(local_branches, {
  { branch = "main", path = "/repo", primary = true, current = false },
})
git_branches.attach_worktrees(remote_branches, {
  { branch = "main", path = "/repo", primary = true, current = false },
})
check(local_branches[1].worktree and local_branches[1].worktree.path == "/repo", "local branch should link to worktree")
check(local_branches[1].text:find("/repo", 1, true) ~= nil, "worktree path should be searchable in branch picker")
check(remote_branches[1].worktree == nil, "remote refs must not be treated as attached worktree branches")

if #failures > 0 then
  io.stderr:write(("characterization failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("characterization passed: %d assertions"):format(assertions))
