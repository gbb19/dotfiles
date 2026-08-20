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
end

local function wait_for_view(view)
  local file_opened = false
  if view and view.emitter and type(view.emitter.once) == "function" then
    view.emitter:once("file_open_post", function() file_opened = true end)
  end
  local ready = vim.wait(3000, function()
    if file_opened then return true end
    if not view or not view.ready or not view.panel then return false end
    if type(view.panel.cur_file) == "function" then return view.panel:cur_file() ~= nil end
    return view.panel.cur_file ~= nil
  end, 10)
  vim.wait(50)
  return ready
end

local temp_root = vim.fn.tempname()
local original_cache_home = vim.env.XDG_CACHE_HOME
vim.env.XDG_CACHE_HOME = temp_root
local actions = require("plugins.diffview.actions")
local repo = vim.fs.joinpath(temp_root, "repo")
vim.fn.mkdir(repo, "p")
run({ "init", "-q", "-b", "main" }, repo)
run({ "config", "user.email", "slots@example.invalid" }, repo)
run({ "config", "user.name", "Diffview Slots Test" }, repo)
run({ "config", "commit.gpgsign", "false" }, repo)
vim.fn.writefile({ "base" }, vim.fs.joinpath(repo, "tracked.txt"))
run({ "add", "tracked.txt" }, repo)
run({ "commit", "-q", "-m", "base" }, repo)
vim.fn.writefile({ "changed" }, vim.fs.joinpath(repo, "tracked.txt"))
run({ "add", "tracked.txt" }, repo)
run({ "commit", "-q", "-m", "change" }, repo)
vim.fn.writefile({ "working tree" }, vim.fs.joinpath(repo, "tracked.txt"))

local source_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local working_view
local history_view
local replacement_view

local ok, err = xpcall(function()
  vim.cmd.lcd(repo)

  working_view = actions.open_working_diff()
  local working_tab = working_view and working_view.tabpage
  check(working_tab and working_tab ~= source_tab, "working-tree action should open a child tab")
  check(wait_for_view(working_view), "working-tree action should finish opening before lifecycle checks")

  vim.api.nvim_set_current_tabpage(source_tab)
  history_view = actions.open_project_history()
  local history_tab = history_view and history_view.tabpage
  check(history_tab and history_tab ~= working_tab, "different actions should retain separate Diffview tabs")
  check(wait_for_view(history_view), "history action should finish opening before lifecycle checks")
  check(vim.api.nvim_tabpage_is_valid(working_tab), "opening history must preserve the working-tree view")

  vim.api.nvim_set_current_tabpage(source_tab)
  local failed = pcall(actions.open_command, "DotfilesInvalidDiffviewCommand", { slot = "working-tree" })
  check(not failed, "an invalid replacement command should report failure")
  check(vim.api.nvim_tabpage_is_valid(working_tab), "a failed replacement must preserve the previous slot view")

  vim.api.nvim_set_current_tabpage(source_tab)
  replacement_view = actions.open_working_diff()
  local replacement_tab = replacement_view and replacement_view.tabpage
  check(replacement_tab and replacement_tab ~= working_tab, "reopening an action should create fresh context")
  check(wait_for_view(replacement_view), "replacement action should finish opening before close-order checks")
  check(not vim.api.nvim_tabpage_is_valid(working_tab), "a successful replacement should close the old slot view")
  check(vim.api.nvim_tabpage_is_valid(history_tab), "replacing one slot must preserve other action views")

  vim.api.nvim_set_current_tabpage(source_tab)
  check(actions.close(), "closing from the source should close the most recently used child")
  check(not vim.api.nvim_tabpage_is_valid(replacement_tab), "source close should target the newest action view first")
  check(vim.api.nvim_tabpage_is_valid(history_tab), "source close should remove only one child")

  check(actions.close(), "repeated source close should close the next child")
  check(not vim.api.nvim_tabpage_is_valid(history_tab), "repeated source close should drain views by recency")
end, debug.traceback)

for _, view in ipairs({ replacement_view, history_view, working_view }) do
  local tabpage = view and view.tabpage
  if tabpage and vim.api.nvim_tabpage_is_valid(tabpage) then
    vim.api.nvim_set_current_tabpage(tabpage)
    pcall(vim.cmd, "DiffviewClose")
  end
end
if vim.api.nvim_tabpage_is_valid(source_tab) then vim.api.nvim_set_current_tabpage(source_tab) end
pcall(vim.cmd.lcd, original_cwd)
vim.env.XDG_CACHE_HOME = original_cache_home
vim.wait(200)
vim.api.nvim_create_autocmd("VimLeave", {
  once = true,
  callback = function() vim.fn.delete(temp_root, "rf") end,
})
if not ok then error(err) end

if #failures > 0 then
  io.stderr:write(
    ("Diffview action slot test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Diffview action slot test passed: %d assertions"):format(assertions))
