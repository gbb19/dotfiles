local M = {}
local utils = require("core.notify")
local git_branches = require("core.git.branches")
local git_repo = require("core.git.repo")
local git_feature = require("core.git.feature")
local progress = require("plugins.diffview.progress")
local navigation = require("plugins.diffview.navigation")
local view_tabs = require("plugins.diffview.tabs")

local branch_cache = {}
local active_actions = {}

local slots = {
  working_tree = "working-tree",
  line_history = "line-history",
  file_history = "file-history",
  project_history = "project-history",
  branch_diff = "branch-diff",
  branch_history = "branch-history",
  line_feature = "line-feature",
}

local function cache_key(context) return context.root .. ":" .. context.branch end

local function cancel_action(state)
  if not state then return end
  local cancel = state.cancel
  state.cancel = function() end
  pcall(cancel)
end

local function begin_action()
  local tabs = require("core.workspace_tabs")
  local tabpage = vim.api.nvim_get_current_tabpage()
  local workspace = tabs.effective_workspace_tab(tabpage) or tabpage
  cancel_action(active_actions[workspace])
  local state = {
    cwd = vim.fn.getcwd(),
    tabpage = tabpage,
    workspace = workspace,
    cancel = function() end,
  }
  active_actions[workspace] = state
  return state
end

local function action_active(state)
  if
    active_actions[state.workspace] ~= state
    or not vim.api.nvim_tabpage_is_valid(state.tabpage)
    or vim.api.nvim_get_current_tabpage() ~= state.tabpage
  then
    return false
  end
  return vim.fs.normalize(vim.fn.getcwd()) == vim.fs.normalize(state.cwd)
end

local function action_current(state) return active_actions[state.workspace] == state end

local function set_action_cancel(state, cancel)
  if not action_current(state) then
    pcall(cancel)
    return
  end
  state.cancel = cancel
end

local function find_tab(root, slot, parent)
  local tabs = require("core.workspace_tabs")
  local target
  local target_last_used = -1
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if
      view_tabs.is_diffview(tabpage)
      and tabs.root(tabpage) == root
      and (not parent or tabs.parent(tabpage) == parent)
      and (not slot or view_tabs.slot(tabpage) == slot)
    then
      local last_used = view_tabs.last_used(tabpage)
      if not target or last_used > target_last_used then
        target = tabpage
        target_last_used = last_used
      end
    end
  end
  return target
end

local function current_view()
  local ok, lib = pcall(require, "diffview.lib")
  return ok and lib.get_current_view() or nil
end

local function close_tab(tabpage, opts)
  if not tabpage or not vim.api.nvim_tabpage_is_valid(tabpage) then return false end

  opts = opts or {}
  local original = vim.api.nvim_get_current_tabpage()
  if original ~= tabpage then vim.api.nvim_set_current_tabpage(tabpage) end

  local view = current_view()
  local view_cache_key = view and view._dotfiles_branch_cache_key
  require("plugins.diffview")
  local ok, err = pcall(vim.cmd, "DiffviewClose")
  if not ok then
    utils.notify("diffview_action_failed", err)
    if vim.api.nvim_tabpage_is_valid(original) then vim.api.nvim_set_current_tabpage(original) end
    return false
  end

  if view_cache_key and opts.clear_branch_cache ~= false then branch_cache[view_cache_key] = nil end
  if view then view._dotfiles_branch_cache_key = nil end

  local return_to = opts.return_to or (original ~= tabpage and original or nil)
  if return_to and vim.api.nvim_tabpage_is_valid(return_to) then vim.api.nvim_set_current_tabpage(return_to) end
  return true
end

---@class DotfilesDiffviewOpenOptions
---@field slot? string Stable action owner within the source workspace.

---@param command string
---@param opts? DotfilesDiffviewOpenOptions
function M.open_command(command, opts)
  opts = opts or {}
  local slot = opts.slot
  if not slot then
    if command:match("DiffviewOpen") then
      slot = slots.working_tree
    elseif command:match("DiffviewFileHistory") then
      slot = slots.project_history
    end
  end
  local tabs = require("core.workspace_tabs")
  local parent = tabs.effective_workspace_tab()
  local root = parent and tabs.root(parent) or tabs.root()
  local previous = slot and parent and find_tab(root, slot, parent) or nil
  local progress_record = command:match("^DiffviewOpen") and progress.start() or nil
  require("plugins.diffview")
  local source_tab = vim.api.nvim_get_current_tabpage()
  local ok, err = pcall(function()
    tabs.with_transient("diffview", function() vim.cmd(command) end)
  end)
  if not ok then
    progress.finish(progress_record, "Failed to open")
    error(err, 0)
  end
  local view = current_view()
  if not view or view.tabpage == source_tab then
    progress.finish(progress_record, "Failed to open")
    return nil
  end

  if slot then view_tabs.set_slot(view.tabpage, slot) end
  view_tabs.touch(view.tabpage)

  -- Create the replacement first so an invalid command cannot destroy the
  -- last usable view for this action. Closing through DiffviewClose preserves
  -- the plugin's normal view_closed cleanup contract.
  if previous and previous ~= view.tabpage and vim.api.nvim_tabpage_is_valid(previous) then
    close_tab(previous, { clear_branch_cache = false, return_to = view.tabpage })
  end
  return view
end

function M.open_working_diff()
  local view = M.open_command("DiffviewOpen", { slot = slots.working_tree })
  if view and view.adapter.config_key == "git" then
    require("plugins.diffview.review_highlights").start(view, {
      root = view.adapter.ctx.toplevel,
      base = "HEAD",
      base_mode = "working-tree",
    })
  end
  return view
end

local function changed_row(hunk, side)
  local row = hunk[side .. "_row"]
  local content = hunk[side .. "_content"]
  local first_change = content and content[1]
  if first_change then row = row + first_change[1] - 1 end
  return math.max(row, 1)
end

local function normalize_line(line) return vim.trim(line or ""):gsub("%s+", " ") end

local function make_line_anchor(bufnr, row)
  local first = math.max(row - 2, 1)
  local last = math.min(row + 2, vim.api.nvim_buf_line_count(bufnr))
  local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)
  local anchor = {}
  for index, line in ipairs(lines) do
    anchor[first + index - 1 - row] = normalize_line(line)
  end
  return anchor
end

local function find_anchor_row(lines, anchor, fallback)
  local target = anchor and anchor[0]
  if not target or target == "" then return fallback end

  local best_row, best_score, best_distance
  for row, line in ipairs(lines) do
    if normalize_line(line) == target then
      local score = 100
      for offset = -2, 2 do
        local expected = anchor[offset]
        local candidate = lines[row + offset]
        if offset ~= 0 and expected and candidate and normalize_line(candidate) == expected then
          score = score + 3 - math.abs(offset)
        end
      end

      local distance = math.abs(row - fallback)
      if not best_score or score > best_score or (score == best_score and distance < best_distance) then
        best_row, best_score, best_distance = row, score, distance
      end
    end
  end
  return best_row or fallback
end

local function focus_line_history_hunk(view, file, anchor)
  if not view.panel or not view.panel.cur_item or view.panel.cur_item[2] ~= file then return false end

  local log_entry = view.panel.cur_item[1]
  if not log_entry or type(log_entry.get_diff) ~= "function" or not file.path then return false end

  local ok, diff = pcall(log_entry.get_diff, log_entry, file.path)
  local hunk = ok and diff and diff.hunks and diff.hunks[1] or nil
  local layout = view.cur_layout
  if not hunk or not layout or not layout.a or not layout.b then return false end

  local function set_cursor(win, fallback)
    if not win.id or not vim.api.nvim_win_is_valid(win.id) then return false end
    local bufnr = vim.api.nvim_win_get_buf(win.id)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local row = find_anchor_row(lines, anchor, math.min(fallback, #lines))
    return pcall(vim.api.nvim_win_set_cursor, win.id, { row, 0 })
  end

  set_cursor(layout.a, changed_row(hunk, "old"))
  set_cursor(layout.b, changed_row(hunk, "new"))

  local main_win = type(layout.get_main_win) == "function" and layout:get_main_win() or layout.b
  if not main_win or not main_win.id or not vim.api.nvim_win_is_valid(main_win.id) then return false end
  vim.api.nvim_win_call(main_win.id, function() vim.cmd("normal! zvzz") end)
  return true
end

local function attach_line_history_focus(view, anchor)
  if not view or not view.emitter or type(view.emitter.on) ~= "function" or view._dotfiles_line_history_focus then
    return
  end

  view._dotfiles_line_history_focus = true
  view.emitter:on("file_open_post", function(_, file)
    vim.schedule(function() focus_line_history_hunk(view, file, anchor) end)
  end)
end

function M.open_line_history()
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local anchor = make_line_anchor(vim.api.nvim_get_current_buf(), line)
  local view = M.open_command(("%d,%dDiffviewFileHistory"):format(line, line), { slot = slots.line_history })
  attach_line_history_focus(view, anchor)
  return view
end

function M.open_file_history()
  return M.open_command("DiffviewFileHistory --first-parent %", { slot = slots.file_history })
end

function M.open_project_history()
  return M.open_command("DiffviewFileHistory --first-parent", { slot = slots.project_history })
end

M.goto_file_edit = navigation.goto_file_edit

function M.close()
  -- Diffview's panel cleanup deletes its panel buffer directly.  Neovim
  -- rejects that operation while the command-line window is active (E11),
  -- so defer the close until CmdwinLeave instead of letting the exception
  -- escape from the DiffviewClose command callback.
  if vim.fn.getcmdwintype() ~= "" then
    vim.api.nvim_create_autocmd("CmdwinLeave", {
      once = true,
      callback = function() vim.schedule(M.close) end,
    })
    return
  end

  local tabs = require("core.workspace_tabs")
  local current = vim.api.nvim_get_current_tabpage()
  local target
  if tabs.is_transient(current) and tabs.kind(current) == "diffview" then
    target = current
  else
    -- `<leader>gx` is global.  If it is pressed from the parent worktab,
    -- close that worktab's child instead of leaving the user on the parent
    -- while the Diffview tab remains alive.
    local workspace = tabs.effective_workspace_tab(current)
    target = workspace and find_tab(tabs.root(workspace), nil, workspace) or nil
  end
  if not target then return false end

  local parent = tabs.parent(target) or tabs.effective_workspace_tab(target)
  local state = begin_action()
  if not close_tab(target, { return_to = parent }) then return false end

  -- Diffview owns the child tab and normally removes it synchronously.  The
  -- scheduled focus makes the contract explicit and also handles versions
  -- that finish tab cleanup on the next event-loop turn.
  if parent and vim.api.nvim_tabpage_is_valid(parent) then
    vim.schedule(function()
      if
        action_current(state)
        and vim.api.nvim_tabpage_is_valid(parent)
        and vim.api.nvim_get_current_tabpage() == parent
      then
        vim.api.nvim_set_current_tabpage(parent)
      end
    end)
  end
  return true
end

function M.reset_base()
  local state = begin_action()
  local cancel = git_repo.context_async(state.cwd, function(context, context_error)
    if not action_active(state) then return end
    state.cancel = function() end
    if not context then
      utils.notify("git_not_repo", context_error)
      return
    end
    branch_cache[cache_key(context)] = nil
    utils.notify("diffview_cache_cleared")
  end)
  set_action_cancel(state, cancel)
end

function M.toggle_highlight(bufnr) return require("plugins.diffview.review_highlights").toggle_all(bufnr) end

local function format_branch(item)
  local align = Snacks.picker.util.align
  local result = {
    item.current and { align("* ", 2), "SnacksPickerGitBranchCurrent" } or { align("  ", 2) },
    { item.branch, "SnacksPickerGitBranch" },
  }
  if item.is_remote then return result end

  local status = {}
  if item.ahead then status[#status + 1] = { "↑" .. item.ahead, "SnacksPickerGitAhead" } end
  if item.behind then
    if #status > 0 then status[#status + 1] = { " " } end
    status[#status + 1] = { "↓" .. item.behind, "SnacksPickerGitBehind" }
  end
  if item.gone then status[#status + 1] = { "[gone]", "SnacksPickerGitGone" } end
  if #status > 0 then
    result[#result + 1] = { " " }
    vim.list_extend(result, status)
  end
  return result
end

local function resolve_base(state, context, callback)
  if not action_active(state) then return end
  local key = cache_key(context)
  if branch_cache[key] then
    callback(branch_cache[key])
    return
  end

  local ok, snacks = pcall(require, "snacks")
  if not ok or not snacks.picker then
    vim.ui.input({ prompt = "Base branch: ", default = "origin/" }, function(input)
      if not action_active(state) or not input or input == "" then return end
      branch_cache[key] = input
      callback(input)
    end)
    return
  end

  local picker
  local preview_timer
  local confirmed = false
  local function stop_preview()
    if not preview_timer then return end
    pcall(vim.uv.timer_stop, preview_timer)
    preview_timer = nil
  end
  local function finder(_, ctx)
    return function(cb)
      local branches
      local cancel = git_branches.list_async(context.root, function(items)
        branches = items or {}
        ctx.async:resume()
      end)
      ctx.async:on("abort", function() cancel() end)
      ctx.async:suspend()
      if ctx.async:aborted() then return end
      local still_active = ctx.async:schedule(function() return action_active(state) end)
      if ctx.async:aborted() or not still_active or not branches or (ctx.picker and ctx.picker.closed) then return end
      for _, item in ipairs(ctx.filter:filter(branches)) do
        cb(item)
      end
    end
  end

  picker = snacks.picker({
    source = "git_branches",
    title = "Select Base Branch for Diff",
    finder = finder,
    format = format_branch,
    preview = function(ctx)
      if not ctx.item or not ctx.item.branch then return end
      ctx.preview:set_title("Branch: " .. ctx.item.branch)
      stop_preview()
      preview_timer = vim.defer_fn(function()
        preview_timer = nil
        if ctx.picker and not ctx.picker.closed and ctx.buf and vim.api.nvim_buf_is_valid(ctx.buf) then
          local command = {
            "git",
            "-c",
            "core.quotepath=false",
            "--no-pager",
            "log",
            "-n",
            "15",
            "--stat",
            ctx.item.branch,
          }
          pcall(require("snacks.picker.preview").cmd, command, ctx, { ft = "git" })
        end
      end, 80)
    end,
    confirm = function(active_picker, item)
      if not action_active(state) or not item or not item.branch then return end
      confirmed = true
      branch_cache[key] = item.branch
      stop_preview()
      active_picker:close()
      state.cancel = function() end
      if action_active(state) then callback(item.branch) end
    end,
  })
  set_action_cancel(state, function()
    stop_preview()
    if picker and not picker.closed and not confirmed then picker:close() end
  end)
end

function M.open_branch_diff()
  local state = begin_action()
  local cancel = git_repo.context_async(state.cwd, function(context, context_error)
    if not action_active(state) then return end
    state.cancel = function() end
    if not context then
      utils.notify("git_not_repo", context_error)
      return
    end
    resolve_base(state, context, function(base)
      if not action_active(state) then return end
      utils.notify("diffview_open_diff", base)
      local view = M.open_command("DiffviewOpen " .. base .. "...", { slot = slots.branch_diff })
      if view then
        view._dotfiles_branch_cache_key = cache_key(context)
        require("plugins.diffview.review_highlights").start(view, { root = context.root, base = base })
      end
    end)
  end)
  set_action_cancel(state, cancel)
end

function M.open_branch_history()
  local state = begin_action()
  local cancel = git_repo.context_async(state.cwd, function(context, context_error)
    if not action_active(state) then return end
    state.cancel = function() end
    if not context then
      utils.notify("git_not_repo", context_error)
      return
    end
    resolve_base(state, context, function(base)
      if not action_active(state) then return end
      utils.notify("diffview_open_history", base)
      local view = M.open_command(string.format("DiffviewFileHistory --first-parent %s..HEAD %%", base), {
        slot = slots.branch_history,
      })
      if view then view._dotfiles_branch_cache_key = cache_key(context) end
    end)
  end)
  set_action_cancel(state, cancel)
end

function M.open_line_feature_diff()
  local bufnr = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  if file == "" or vim.bo[bufnr].buftype ~= "" then
    utils.notify("buffer_no_name")
    return
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
  local state = begin_action()

  local function line_action_active()
    return action_active(state)
      and vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_get_current_buf() == bufnr
      and vim.api.nvim_buf_get_name(bufnr) == file
      and vim.api.nvim_buf_get_changedtick(bufnr) == changedtick
  end

  local cancel = git_repo.context_async(state.cwd, function(context)
    if not line_action_active() then return end
    state.cancel = function() end
    if not context then
      utils.notify("git_not_repo")
      return
    end

    local feature_cancel = git_feature.resolve_line_commit_async(file, line, context.root, function(result, err)
      if not line_action_active() then return end
      state.cancel = function() end
      if not result then
        utils.notify(err)
        return
      end
      utils.notify(result.kind == "merge" and "git_open_merge" or "git_open_commit", result.detail)
      local view = M.open_command("DiffviewOpen " .. result.commit .. "^!", { slot = slots.line_feature })
      if view then
        require("plugins.diffview.review_highlights").start(view, {
          root = context.root,
          base = result.commit .. "^",
          base_mode = "revision",
        })
      end
    end)
    set_action_cancel(state, feature_cancel)
  end)
  set_action_cancel(state, cancel)
end

M._find_tab = find_tab
M._line_history_changed_row = changed_row
M._line_history_find_anchor_row = find_anchor_row

return M
