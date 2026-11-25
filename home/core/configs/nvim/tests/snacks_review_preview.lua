local highlights = require("plugins.diffview.review_highlights")
local integration = require("plugins.snacks.review_preview")
local assertions = 0
local function check(condition, message)
  assertions = assertions + 1
  assert(condition, message)
end
local function wait(predicate, message) check(vim.wait(5000, predicate, 10), message) end

local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local function git(args)
  local command = { "git", "-C", root }
  vim.list_extend(command, args)
  local result = vim.system(command, { text = true }):wait()
  assert(result.code == 0, result.stderr)
end
local function write(name, lines) vim.fn.writefile(lines, root .. "/" .. name) end
git({ "init", "-q", "-b", "main" })
git({ "config", "user.name", "Preview Test" })
git({ "config", "user.email", "preview@example.invalid" })
git({ "config", "commit.gpgsign", "false" })
write("changed.txt", { "same", "old value", "removed", "tail" })
write("staged.txt", { "before staging" })
write("unchanged.txt", { "unchanged" })
write("old.txt", { "one", "two", "old", "three", "four" })
git({ "add", "." })
git({ "commit", "-qm", "base" })
write("changed.txt", { "same", "new value", "tail", "added" })
write("staged.txt", { "after staging" })
git({ "add", "staged.txt" })
git({ "mv", "old.txt", "renamed.txt" })
write("renamed.txt", { "one", "two", "new", "three", "four" })
write("new.txt", { "new file" })

local source_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local function press(keys) vim.fn.maparg(vim.g.mapleader .. keys, "n", false, true).callback() end

vim.cmd.lcd(root)
press("gD")
local view = require("diffview.lib").get_current_view()
local session = view and highlights._test.session(view)
check(session ~= nil, "<leader>gD should start inline review highlights")
vim.api.nvim_set_current_tabpage(source_tab)

local function marks(buf) return vim.api.nvim_buf_get_extmarks(buf, session.namespace, 0, -1, { details = true }) end
local function has(buf, group)
  for _, mark in ipairs(marks(buf)) do
    if mark[4].hl_group == group then return true end
    for _, line in ipairs(mark[4].virt_lines or {}) do
      for _, chunk in ipairs(line) do
        if chunk[2] == group then return true end
      end
    end
  end
  return false
end

local function check_picker(source, file, mapping, set_query)
  local active = Snacks.picker.get({ source = source, tab = false })[1]
  check(active ~= nil, mapping .. " should open its picker")
  wait(function() return active.input.win:valid() end, mapping .. " should show its search input")
  set_query(active.input)
  active:find()
  wait(function()
    local item = active.preview.item
    return item and vim.fs.basename(item.file or "") == file and has(active.preview.win.buf, "DiffText")
      and vim.tbl_contains(vim.api.nvim__ns_get(session.namespace).wins, active.preview.win.win)
  end, mapping .. " should show inline diff in its preview")
  active:close()
end

press("ff")
check_picker("files", "staged.txt", "<leader>ff", function(input) input:set("staged.txt") end)
local original_input = vim.ui.input
vim.ui.input = function(_, callback) callback(nil) end
press("fg")
vim.ui.input = original_input
check_picker("grep", "changed.txt", "<leader>fg", function(input) input:set(nil, "new value") end)
press("gx")
check(highlights._test.session(view) == nil, "closing <leader>gD should stop its highlights")
vim.cmd.lcd(original_cwd)

view = {}
highlights.start(view, { root = root, base = "main" })
session = highlights._test.session(view)
wait(function() return session.base ~= nil end, "review base should resolve")

local picker = Snacks.picker({
  items = { { file = root .. "/changed.txt", text = "changed.txt" } },
  format = "file",
  enter = false,
  show_delay = 0,
  layout = { preset = "default", preview = true },
})
wait(function() return picker.preview.win:valid() end, "picker preview should open")
check(picker.opts.preview == integration.file, "default file preview should use the review integration")

-- Drive the actual Snacks file previewer with the same context as Preview:show.
local function show(name, extra)
  local item = vim.tbl_extend("force", { file = root .. "/" .. name, text = name }, extra or {})
  local previous = picker.preview.item
  picker.preview.item = item
  local ctx = setmetatable({ picker = picker, preview = picker.preview, item = item, prev = previous }, {
    __index = function(_, key)
      if key == "buf" then return picker.preview.win.buf end
      if key == "win" then return picker.preview.win.win end
    end,
  })
  integration.file(ctx)
  return ctx.buf
end
local buf = show("changed.txt")
wait(function() return has(buf, "DiffChange") end, "unopened file preview should show modified lines")
check(has(buf, "DiffText"), "preview should show inline changes")
check(has(buf, "DiffAdd"), "preview should show added lines")
check(has(buf, "DiffDelete"), "preview should show deleted virtual lines")

show("changed.txt", { pos = { 3, 0 } })
check(has(buf, "DiffChange"), "moving between grep matches in one file should retain its diff")
highlights.toggle_all(buf)
check(#marks(buf) == 0, "hiding the review should clear the preview")
highlights.toggle_all(buf)
check(has(buf, "DiffChange"), "showing the review should restore the preview")
highlights.refresh(view)
wait(function() return has(buf, "DiffChange") end, "refreshing the review should redraw the preview")

show("unchanged.txt")
wait(function() return session.blobs[session.base .. ":unchanged.txt"] ~= nil end, "next file should be requested")
check(#marks(buf) == 0, "switching files should clear the previous diff")
show("renamed.txt")
wait(function() return has(buf, "DiffChange") end, "renamed preview should compare against the old path")
check(not has(buf, "DiffAdd"), "renamed file should not appear entirely added")
show("new.txt")
wait(function() return has(buf, "DiffAdd") end, "untracked preview should show additions")
show("missing.txt")
check(#marks(buf) == 0, "file error previews must not contain review marks")

-- Delay a real blob read, then reuse the scratch buffer before it completes.
session.blobs = {}
local original_system = vim.system
local pending = {}
vim.system = function(command, opts, callback)
  if opts and opts.cwd == session.root and vim.tbl_contains(command, "show") then
    return original_system(command, opts, function(result)
      pending[#pending + 1] = function() callback(result) end
    end)
  end
  return original_system(command, opts, callback)
end
show("changed.txt")
wait(function() return #pending > 0 end, "blob request should be delayed")
show("missing.txt")
vim.system = original_system
for _, callback in ipairs(pending) do
  callback()
end
vim.wait(100)
check(#marks(buf) == 0, "late Git results must not paint a different preview")

show("changed.txt")
wait(function() return has(buf, "DiffChange") end, "returning to a file should restore its diff")
highlights.stop(view)
check(#marks(buf) == 0, "closing the review should clear scratch preview highlights")
show("changed.txt")
check(#marks(buf) == 0, "without an active review the file preview should stay normal")
highlights.start(view, { root = root, base = "main" })
session = highlights._test.session(view)
wait(function() return has(buf, "DiffChange") end, "starting a review should update an already open preview")

local source = vim.fn.bufadd(root .. "/changed.txt")
vim.fn.bufload(source)
vim.api.nvim_buf_set_lines(source, 0, 1, false, { "unsaved edit" })
check(show("changed.txt", { buf = source }) == source, "loaded buffers should retain unsaved contents")
wait(function() return has(source, "DiffChange") end, "loaded buffer preview should retain review highlights")
picker:close()
check(has(source, "DiffChange"), "closing the picker must preserve source buffer highlights")
vim.bo[source].modified = false
highlights.stop(view)
check(#marks(source) == 0, "closing the review should clear source highlights")

for _, preview in ipairs({ "diff", "git_show", "directory" }) do
  local opts = { preview = preview }
  integration.configure(opts)
  check(opts.preview == preview, "custom preview should remain intact: " .. preview)
end
local closed = false
local opts = { on_close = function() closed = true end }
integration.configure(opts)
opts.on_close({})
check(closed, "existing picker close handlers should still run")
-- The preview fixture leaves an unnamed regular buffer modified; keep :qa in
-- tests/run.sh able to finish without prompting after this test passes.
if vim.api.nvim_buf_is_valid(buf) then vim.bo[buf].modified = false end
print(("Snacks review preview test passed: %d assertions"):format(assertions))
