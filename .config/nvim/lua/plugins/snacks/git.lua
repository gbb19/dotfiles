-- Git branch picker UI.

local M = {}
local preview_timer = nil
local ensure_unfixed_window = nil
local active_open = nil
local git_help = require("plugins.snacks.git_help")
local dashboard_git = require("plugins.snacks.dashboard_git")
local worktree_statusline = require("plugins.lualine.worktree")

local help_entries = {
  { key = "<CR>", desc = "Checkout branch or switch to its worktree" },
  { key = "<C-a>", desc = "Fetch, then create and checkout a new branch" },
  { key = "<C-e>", desc = "Rename the selected local branch" },
  { key = "<C-o>", desc = "Recover an archived local branch" },
  { key = "<C-r>", desc = "Fetch remotes and refresh status" },
  { key = "<C-x>", desc = "Delete the selected local branch" },
  { key = "?", desc = "Close keymap help" },
}

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Git Branches" }) end

local function refresh_git_ui()
  dashboard_git.refresh_if_visible()
  worktree_statusline.refresh()
end

local function start_picker_progress(active_picker, message)
  local win = active_picker and active_picker.list and active_picker.list.win and active_picker.list.win.win
  if not win or not vim.api.nvim_win_is_valid(win) then return nil end
  local ok, spinner = pcall(require, "snacks.picker.util.spinner")
  if not ok or type(spinner.loading) ~= "function" then return nil end
  local created, progress = pcall(spinner.loading, message, { win = win })
  return created and progress or nil
end

local function stop_picker_progress(progress)
  if progress then pcall(progress.stop, progress) end
end

local function worktree_status(worktree)
  if worktree.status_loading then return "checking", "Comment" end
  if worktree.status_error then return "status?", "DiagnosticWarn" end
  if worktree.dirty then return "dirty", "DiagnosticWarn" end
  return "clean", "DiagnosticOk"
end

local function normalize_cwd(cwd)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(cwd, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function cancel_open(state)
  if not state or state.cancelled then return end
  state.cancelled = true
  local cancel = state.cancel
  state.cancel = function() end
  cancel()
end

local function open_active(state, root)
  if active_open ~= state or state.cancelled then return false end
  if not vim.api.nvim_tabpage_is_valid(state.tabpage) or vim.api.nvim_get_current_tabpage() ~= state.tabpage then
    return false
  end
  if normalize_cwd(vim.fn.getcwd()) ~= state.cwd then return false end
  local security = require("core.workspace_security")
  if not security.is_trusted() then return false end
  return not root or security.is_root_trusted(root)
end

---Open the Git branch picker.
---@param picker_opts? table
---@return snacks.Picker|nil
function M.open(picker_opts)
  if active_open then
    cancel_open(active_open)
    active_open = nil
  end
  if not require("core.workspace_security").require_trusted("Git branches") then return end
  if ensure_unfixed_window and not ensure_unfixed_window() then return end
  picker_opts = picker_opts or {}
  local git_branches = require("core.git.branches")
  local worktrees = require("core.git.worktrees")
  local state = {
    tabpage = vim.api.nvim_get_current_tabpage(),
    cwd = normalize_cwd(vim.fn.getcwd()),
    cancelled = false,
    cancel = function() end,
  }
  active_open = state
  local worktree_context
  local cancel_status = function() end
  local context_cancel = function() end
  local refresh_generation = 0
  local operation_running = false
  local fetch_running = false
  local fetch_waiters = {}
  local picker

  state.cancel = function()
    context_cancel()
    context_cancel = function() end
    cancel_status()
    cancel_status = function() end
  end

  local function mark_loading()
    if not worktree_context then return end
    for _, worktree in ipairs(worktree_context.worktrees) do
      if worktree.branch then worktree.status_loading = true end
    end
  end

  local function render_status()
    if picker and not picker.closed then picker.list:update({ force = true }) end
  end

  local function scan_status()
    cancel_status()
    if not worktree_context then
      cancel_status = function() end
      return
    end
    local attached = {}
    for _, worktree in ipairs(worktree_context.worktrees) do
      if worktree.branch then attached[#attached + 1] = worktree end
    end
    local status_context = vim.tbl_extend("force", {}, worktree_context)
    status_context.worktrees = attached
    cancel_status = worktrees.statuses_async(status_context, render_status)
    render_status()
  end

  local function refresh_local()
    refresh_generation = refresh_generation + 1
    local generation = refresh_generation
    cancel_status()
    context_cancel()
    context_cancel = worktrees.context_async(state.cwd, function(refreshed)
      context_cancel = function() end
      if generation ~= refresh_generation or not refreshed or not picker or picker.closed then return end
      if not open_active(state, refreshed.root) then return end
      worktree_context = refreshed
      mark_loading()
      picker:refresh()
      scan_status()
    end)
  end

  local function fetch_and_refresh(callback)
    if callback then fetch_waiters[#fetch_waiters + 1] = callback end
    if fetch_running then return end
    if not worktree_context then
      refresh_local()
      local waiters = fetch_waiters
      fetch_waiters = {}
      for _, waiter in ipairs(waiters) do
        waiter(false)
      end
      return
    end
    fetch_running = true
    local progress = start_picker_progress(picker, "Fetching all remotes...")
    worktrees.fetch_async(worktree_context, function(ok, err)
      fetch_running = false
      local waiters = fetch_waiters
      fetch_waiters = {}
      stop_picker_progress(progress)
      if not picker or picker.closed then return end
      if not ok then
        notify("git_branch_fetch_failed", err)
        for _, waiter in ipairs(waiters) do
          waiter(false)
        end
        return
      end
      refresh_local()
      for _, waiter in ipairs(waiters) do
        waiter(true)
      end
    end)
  end

  local function operation_start(error_key)
    if operation_running then
      notify(error_key, "another branch operation is already running")
      return false
    end
    operation_running = true
    return true
  end

  local function recover_branch()
    if not operation_start("git_branch_recovery_failed") then return end
    local root = worktree_context and worktree_context.primary or vim.fn.getcwd()
    git_branches.list_archives_async(root, function(archives, err)
      operation_running = false
      if not archives then
        notify("git_branch_recovery_failed", err)
        return
      end
      if not picker or picker.closed then return end
      if #archives == 0 then
        notify("git_branch_archive_none")
        return
      end

      vim.ui.select(archives, {
        prompt = "Recover archived branch: ",
        format_item = function(archive)
          local timestamp = archive.timestamp
          local display_time = timestamp:sub(1, 4)
            .. "-"
            .. timestamp:sub(5, 6)
            .. "-"
            .. timestamp:sub(7, 8)
            .. " "
            .. timestamp:sub(10, 11)
            .. ":"
            .. timestamp:sub(12, 13)
            .. ":"
            .. timestamp:sub(14, 15)
            .. "Z"
          local subject = archive.subject ~= "" and (" · " .. archive.subject) or ""
          return ("%s  [%s]  %s%s"):format(archive.branch, display_time, archive.commit:sub(1, 12), subject)
        end,
      }, function(archive)
        if not archive or not picker or picker.closed then return end
        vim.ui.input({
          prompt = ("Recover %s as local branch: "):format(archive.branch),
          default = archive.branch,
        }, function(name)
          if name == nil or not picker or picker.closed then return end
          if not operation_start("git_branch_recovery_failed") then return end
          git_branches.recover_archive_async(archive, name, root, function(ok, recover_err, branch)
            operation_running = false
            if not ok then
              notify("git_branch_recovery_failed", recover_err)
              return
            end
            notify("git_branch_recovered", ("%s · archive kept: %s"):format(branch, archive.tag))
            refresh_local()
          end)
        end)
      end)
    end)
  end

  local function create_branch(item)
    if not item or not item.branch then
      notify("git_branch_create_failed", "select a base branch first")
      return
    end
    local default = item.is_remote and (item.branch:match("^[^/]+/(.+)$") or "") or ""
    vim.ui.input({
      prompt = ("New branch from %s: "):format(item.branch),
      default = default,
    }, function(name)
      if name == nil or not picker or picker.closed then return end
      if not operation_start("git_branch_create_failed") then return end
      git_branches.create_async(name, item, item.cwd or vim.fn.getcwd(), function(ok, err)
        operation_running = false
        if not ok then
          notify("git_branch_create_failed", err)
          refresh_local()
          return
        end
        require("plugins.snacks.resume").clear({ "files", "grep" })
        notify("git_branch_created", "Created and checked out · " .. vim.trim(name))
        refresh_git_ui()
        if picker and not picker.closed then picker:close() end
        vim.cmd.checktime()
      end)
    end)
  end

  local function rename_branch(item)
    if not item or not item.branch then
      notify("git_branch_rename_failed", "select a local branch first")
      return
    end
    if item.is_remote then
      notify("git_branch_rename_failed", "remote-tracking branches cannot be renamed here")
      return
    end
    if item.worktree and not item.worktree.current then
      notify("git_branch_rename_failed", "cannot rename a branch attached to another worktree")
      return
    end
    vim.ui.input({
      prompt = "Rename branch: ",
      default = item.branch,
    }, function(name)
      if name == nil or not picker or picker.closed then return end
      if not operation_start("git_branch_rename_failed") then return end
      git_branches.rename_async(item, name, item.cwd or vim.fn.getcwd(), function(ok, err)
        operation_running = false
        if not ok then
          notify("git_branch_rename_failed", err)
          return
        end
        notify("git_branch_renamed", ("%s → %s"):format(item.branch, vim.trim(name)))
        refresh_git_ui()
        refresh_local()
      end)
    end)
  end

  local function review_archive_delete(item)
    git_branches.unique_commits_async(item, item.cwd or vim.fn.getcwd(), function(commits, err)
      operation_running = false
      if not commits then
        notify("git_branch_archive_failed", err)
        return
      end
      if not picker or picker.closed then return end

      local detail = #commits == 0 and "No commits are reachable only from this branch."
        or table.concat(
          vim.list_extend({
            "Commits reachable only from this branch (up to 20):",
          }, commits),
          "\n"
        )
      notify("git_branch_archive_review", detail)

      vim.ui.select({ "Archive & Force Delete", "Cancel" }, {
        prompt = ("Archive %s as a local recovery tag, then force-delete it?"):format(item.branch),
      }, function(choice)
        if choice ~= "Archive & Force Delete" or not picker or picker.closed then return end
        if not operation_start("git_branch_archive_failed") then return end
        git_branches.archive_and_force_delete_async(item, item.cwd or vim.fn.getcwd(), function(ok, delete_err, tag)
          operation_running = false
          if not ok then
            notify("git_branch_archive_failed", delete_err)
            return
          end
          notify("git_branch_archived_deleted", ("%s · recovery tag: %s"):format(item.branch, tag))
          refresh_local()
        end)
      end)
    end)
  end

  local function delete_branch(item)
    if not item or not item.branch then
      notify("git_branch_delete_failed", "select a local branch first")
      return
    end
    if item.is_remote then
      notify("git_branch_delete_failed", "remote-tracking branches cannot be deleted here")
      return
    end
    if item.current then
      notify("git_branch_delete_failed", "cannot delete the current branch")
      return
    end
    if item.worktree then
      notify("git_branch_delete_failed", "cannot delete a branch attached to a worktree")
      return
    end

    vim.ui.select({ "Delete branch", "Cancel" }, {
      prompt = ("Delete local branch %s? Unmerged branches require an archived force-delete confirmation."):format(
        item.branch
      ),
    }, function(choice)
      if choice ~= "Delete branch" or not picker or picker.closed then return end
      if not operation_start("git_branch_delete_failed") then return end
      git_branches.delete_async(item, item.cwd or vim.fn.getcwd(), function(ok, err, reason)
        if not ok then
          if reason == "not_merged" then
            review_archive_delete(item)
            return
          end
          operation_running = false
          notify("git_branch_delete_failed", err)
          return
        end
        operation_running = false
        notify("git_branch_deleted", "Deleted · " .. item.branch)
        refresh_local()
      end)
    end)
  end

  local function checkout_branch(item)
    if not item or not item.branch then
      notify("git_branch_checkout_failed", "select a branch first")
      return
    end
    if not operation_start("git_branch_checkout_failed") then return end
    local root = item.cwd or vim.fn.getcwd()
    local started = git_branches.checkout_async(item, root, function(ok, err, branch)
      operation_running = false
      if not ok then
        notify("git_branch_checkout_failed", err)
        return
      end
      require("plugins.snacks.resume").clear({ "files", "grep" })
      notify("git_branch_checked_out", "Checked out · " .. branch)
      refresh_git_ui()
      vim.cmd.checktime()
    end)
    if started and picker and not picker.closed then picker:close() end
  end

  mark_loading()
  local config = vim.tbl_deep_extend("force", {
    source = "git_branches",
    title = "Git Branches  [?] keymaps",
    finder = function(_, ctx)
      local root = ctx:git_root()
      return function(cb)
        local branches
        local cancel = git_branches.list_async(root, function(items)
          branches = items or {}
          ctx.async:resume()
        end)
        ctx.async:on("abort", function() cancel() end)
        ctx.async:suspend()
        if ctx.async:aborted() or not branches or ctx.picker.closed then return end
        if worktree_context then git_branches.attach_worktrees(branches, worktree_context.worktrees) end
        for _, item in ipairs(ctx.filter:filter(branches)) do
          cb(item)
        end
      end
    end,
    format = function(item)
      local align = Snacks.picker.util.align
      local formatted = {}
      if item.current then
        table.insert(formatted, { align("● ", 2), "SnacksPickerGitBranchCurrent" })
      else
        table.insert(formatted, { align("  ", 2) })
      end
      table.insert(formatted, { item.branch, "SnacksPickerGitBranch" })

      local status = {}
      if item.is_remote then
        table.insert(status, { "[remote]", "SnacksPickerGitBranch" })
      else
        if item.worktree then
          local kind = item.worktree.primary and "primary" or "WT"
          table.insert(status, { "[" .. kind .. "]", "Special" })
          local state, highlight = worktree_status(item.worktree)
          table.insert(status, { " " })
          table.insert(status, { "[" .. state .. "]", highlight })
        end
        if item.ahead then
          if #status > 0 then table.insert(status, { " " }) end
          table.insert(status, { "↑" .. item.ahead, "SnacksPickerGitAhead" })
        end
        if item.behind then
          if #status > 0 then table.insert(status, { " " }) end
          table.insert(status, { "↓" .. item.behind, "SnacksPickerGitBehind" })
        end
        if item.gone then
          if #status > 0 then table.insert(status, { " " }) end
          table.insert(status, { "[gone]", "SnacksPickerGitGone" })
        end
      end
      if #status > 0 then
        table.insert(formatted, { "  " })
        vim.list_extend(formatted, status)
      end
      return formatted
    end,
    preview = function(ctx)
      if not ctx.item or not ctx.item.branch then return end
      ctx.preview:set_title("Branch: " .. ctx.item.branch)
      if preview_timer then
        pcall(vim.uv.timer_stop, preview_timer)
        preview_timer = nil
      end
      preview_timer = vim.defer_fn(function()
        if ctx.picker and not ctx.picker.closed and ctx.buf and vim.api.nvim_buf_is_valid(ctx.buf) then
          local cmd = {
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
          pcall(require("snacks.picker.preview").cmd, cmd, ctx, { ft = "git" })
        end
      end, 80)
    end,
    confirm = function(picker, item)
      if item and item.worktree and not item.worktree.current and worktree_context then
        picker:close()
        vim.schedule(function()
          local target = worktrees.workspace_path(item.worktree, worktree_context)
          local ok, err = worktrees.jump(target)
          if not ok then require("core.notify").notify("git_worktree_jump_failed", err, { title = "Git Branches" }) end
        end)
        return
      end
      checkout_branch(item)
    end,
    actions = {
      git_branch_create = {
        desc = "Branch · Fetch, then create and checkout from selection",
        action = function(_, item)
          fetch_and_refresh(function(fetched)
            if fetched and picker and not picker.closed then create_branch(item) end
          end)
        end,
      },
      git_branch_rename = {
        desc = "Branch · Rename selected local branch",
        action = function(_, item) rename_branch(item) end,
      },
      git_branch_safe_delete = {
        desc = "Branch · Delete selected local branch",
        action = function(_, item) delete_branch(item) end,
      },
      git_branch_recover = {
        desc = "Branch · Recover from an archive tag",
        action = recover_branch,
      },
      git_branches_refresh = {
        desc = "Branch · Fetch remotes and refresh status",
        action = function() fetch_and_refresh() end,
      },
      git_branch_keymaps = {
        desc = "Branch · Toggle contextual keymap help",
        action = function(active_picker) git_help.toggle(active_picker, "Git Branch Keymaps", help_entries) end,
      },
    },
    win = {
      input = {
        keys = {
          ["<C-a>"] = { "git_branch_create", mode = { "i", "n" } },
          ["<C-e>"] = { "git_branch_rename", mode = { "i", "n" } },
          ["<C-o>"] = { "git_branch_recover", mode = { "i", "n" } },
          ["<C-r>"] = { "git_branches_refresh", mode = { "i", "n" } },
          ["<C-x>"] = { "git_branch_safe_delete", mode = { "i", "n" } },
          ["?"] = { "git_branch_keymaps", mode = { "i", "n" } },
        },
      },
    },
  }, picker_opts)

  local configured_on_close = config.on_close
  config.on_close = function(closed_picker)
    refresh_generation = refresh_generation + 1
    fetch_waiters = {}
    if state.picker == closed_picker or state.picker == nil then
      cancel_open(state)
      if active_open == state then active_open = nil end
    end
    git_help.close(closed_picker)
    if configured_on_close then configured_on_close(closed_picker) end
  end
  picker = Snacks.picker(config)
  state.picker = picker
  scan_status()
  if state.cancelled then return picker end
  context_cancel = worktrees.context_async(state.cwd, function(refreshed)
    context_cancel = function() end
    if not refreshed or not open_active(state, refreshed.root) or not picker or picker.closed then return end
    worktree_context = refreshed
    mark_loading()
    picker:refresh()
    scan_status()
  end)
  return picker
end

--- Register the Git branch picker mapping.
--- @param opts { ensure_unfixed_window: function }
function M.setup(opts)
  ensure_unfixed_window = opts.ensure_unfixed_window
  vim.keymap.set("n", "<leader>gc", function() M.open() end, { desc = "Git Branches (Checkout or Switch Worktree)" })
end

return M
