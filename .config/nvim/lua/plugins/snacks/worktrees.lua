local M = {}
local ensure_unfixed_window = nil
local removing = {}
local creating = {}
local git_help = require("plugins.snacks.git_help")

local help_entries = {
  { key = "<CR>", desc = "Attach to the selected worktree in the current tab" },
  { key = "<C-t>", desc = "Open or focus the worktree in a tcd tab" },
  { key = "<C-a>", desc = "Fetch, then add an existing or new branch worktree" },
  { key = "<C-e>", desc = "Remove a clean inactive worktree" },
  { key = "<C-o>", desc = "Restart and restore the worktree session" },
  { key = "<C-r>", desc = "Refresh worktrees and status" },
  { key = "<C-x>", desc = "Fetch remotes or preview prune" },
  { key = "?", desc = "Close keymap help" },
}

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Git Worktrees" })
end

local function start_progress(message)
  pcall(require, "plugins.fidget")
  local ok, progress = pcall(require, "fidget.progress")
  if not ok or not progress.handle or type(progress.handle.create) ~= "function" then return nil end
  local created, handle = pcall(progress.handle.create, {
    title = "Git Worktree",
    message = message,
    lsp_client = { name = "Git Worktrees" },
  })
  return created and handle or nil
end

local function report_progress(handle, message)
  if not handle then return end
  pcall(function() handle:report({ message = message }) end)
end

local function finish_progress(handle, message)
  if not handle then return end
  pcall(function()
    handle:report({ message = message })
    handle:finish()
  end)
end

local function start_picker_progress(picker, message)
  local win = picker and picker.list and picker.list.win and picker.list.win.win
  if not win or not vim.api.nvim_win_is_valid(win) then return nil end
  local ok, spinner = pcall(require, "snacks.picker.util.spinner")
  if not ok or type(spinner.loading) ~= "function" then return nil end
  local created, progress = pcall(spinner.loading, message, { win = win })
  return created and progress or nil
end

local function stop_picker_progress(progress)
  if progress then pcall(progress.stop, progress) end
end

local function branch_label(item)
  if item.branch then return item.branch end
  return item.head and ("detached@" .. item.head:sub(1, 8)) or "detached"
end

local function worktree_name(item)
  return require("core.git.worktrees").display_name(item)
end

local function item_label(item)
  local name = worktree_name(item)
  if item.primary then return name end
  return ("%s (%s)"):format(name, branch_label(item))
end

local function jump(worktree, context, opts)
  if not worktree then return end
  local core = require("core.git.worktrees")
  local ok, err = core.jump(core.workspace_path(worktree, context), opts)
  if not ok then notify("git_worktree_jump_failed", err) end
end

local function use_worktree(worktree, context, action, action_label)
  if not worktree then return end
  local core = require("core.git.worktrees")
  core.context_async(context.cwd, function(refreshed, refresh_error)
    if not refreshed then
      notify("git_worktree_jump_failed", refresh_error)
      return
    end

    local selected_path = vim.fs.normalize(worktree.path)
    local current
    for _, candidate in ipairs(refreshed.worktrees) do
      if vim.fs.normalize(candidate.path) == selected_path then
        current = candidate
        break
      end
    end
    if not current then
      notify("git_worktree_jump_failed", "selected worktree no longer exists")
      return
    end

    local root = vim.uv.fs_realpath(current.path) or vim.fs.normalize(current.path)
    local target = core.workspace_path(current, refreshed)
    local security = require("core.workspace_security")
    local function admit_and_open(opts)
      local admitted, trust_error = security.admit_root(root, opts)
      if not admitted then
        notify("git_worktree_jump_failed", trust_error)
        return
      end
      local opened, open_error = action(root, target)
      if not opened then notify("git_worktree_jump_failed", open_error) end
    end

    if security.is_root_trusted(root) then
      admit_and_open()
      return
    end

    vim.ui.select({
      { label = "Trust once & " .. action_label, opts = { once = true } },
      { label = "Always trust & " .. action_label, opts = { persist = true } },
      { label = "Cancel" },
    }, {
      prompt = "Trust worktree before " .. action_label .. "? · " .. vim.fn.fnamemodify(root, ":~"),
      format_item = function(choice) return choice.label end,
    }, function(choice)
      if choice and choice.opts then admit_and_open(choice.opts) end
    end)
  end)
end

local function open_tab(worktree, context)
  use_worktree(worktree, context, function(root, target)
    return require("core.workspace_tabs").open(root, target)
  end, "opening a separate tab")
end

local function attach_tab(worktree, context)
  use_worktree(worktree, context, function(root, target)
    return require("core.workspace_tabs").attach(root, target)
  end, "attaching to the current tab")
end

local function with_worktree_name(context, callback)
  local core = require("core.git.worktrees")
  vim.ui.input({
    prompt = "Worktree name: ",
    default = core.suggest_name(context),
  }, function(name)
    if name == nil then return end
    name = vim.trim(name)
    local valid_name, err = core.validate_name(name)
    if not valid_name then
      notify("git_worktree_create_failed", err)
      return
    end
    callback(valid_name)
  end)
end

local function add(branch, context, opts)
  local core = require("core.git.worktrees")
  local name = opts.name or branch
  local key = context.primary .. "\0" .. name
  if creating[key] then
    notify("git_worktree_create_failed", "worktree creation is already in progress")
    return
  end

  creating[key] = true
  local handle = start_progress(("Preparing %s..."):format(name))
  if not handle then notify("git_worktree_creating", name) end
  opts.on_progress = function(stage, detail)
    local messages = {
      refresh = "Refreshing worktrees...",
      validate = ("Validating %s..."):format(detail or branch),
      create = ("Creating %s..."):format(detail or name),
      finalize = "Finalizing worktree...",
    }
    report_progress(handle, messages[stage] or "Working...")
  end

  core.add_async(branch, context, opts, function(worktree, err, created)
    creating[key] = nil
    if not worktree then
      finish_progress(handle, "Creation failed")
      notify("git_worktree_create_failed", err)
      return
    end

    finish_progress(handle, ("Ready · %s"):format(worktree_name(worktree)))
    if created then notify("git_worktree_created", item_label(worktree)) end
    jump(worktree, context)
  end)
end

local function create_new(context)
  vim.ui.input({ prompt = "New branch: " }, function(branch)
    if not branch or vim.trim(branch) == "" then return end
    local bases = {
      { label = "HEAD (current commit)", ref = "HEAD" },
    }
    for _, item in ipairs(require("core.git.branches").list(context.primary)) do
      bases[#bases + 1] = {
        label = item.branch .. (item.is_remote and " [remote]" or ""),
        ref = item.commit,
      }
    end
    vim.ui.select(bases, {
      prompt = "Base revision (Enter keeps HEAD): ",
      format_item = function(item) return item.label end,
    }, function(base)
      if not base then return end
      with_worktree_name(context, function(name)
        add(branch, context, { mode = "new", name = name, base = base.ref })
      end)
    end)
  end)
end

local function use_existing(context)
  local branches = require("core.git.branches").list(context.primary)
  if #branches == 0 then
    notify("git_worktree_create_failed", "no local or remote branches found")
    return
  end

  local attached = {}
  for _, worktree in ipairs(context.worktrees) do
    if worktree.branch then attached[worktree.branch] = worktree end
  end

  vim.ui.select(branches, {
    prompt = "Create worktree from existing branch: ",
    format_item = function(item)
      local status = attached[item.branch] and " [open]" or (item.is_remote and " [remote]" or "")
      return item.branch .. status
    end,
  }, function(branch)
    if not branch then return end
    if attached[branch.branch] then
      jump(attached[branch.branch], context)
      return
    end

    with_worktree_name(context, function(name)
      add(branch.branch, context, { mode = "existing", name = name })
    end)
  end)
end

local function remove(worktree, context, reopen)
  if not worktree then return end
  if worktree.primary or worktree.current then
    notify("git_worktree_remove_failed", worktree.primary
      and "the primary worktree cannot be removed"
      or "cannot remove the active worktree")
    return
  end
  if require("core.workspace_tabs").find(worktree.path) then
    notify("git_worktree_remove_failed", "cannot remove a worktree that is open in a tab")
    return
  end

  vim.ui.select({ "Remove", "Cancel" }, {
    prompt = ("Remove worktree %s? The branch will be kept."):format(item_label(worktree)),
  }, function(choice)
    if choice ~= "Remove" then return end
    local path = vim.fs.normalize(worktree.path)
    if removing[path] then
      notify("git_worktree_remove_failed", "worktree removal is already in progress")
      return
    end
    removing[path] = true
    local handle = start_progress(("Checking %s..."):format(worktree_name(worktree)))
    if not handle then notify("git_worktree_removing", item_label(worktree)) end
    require("core.git.worktrees").remove_async(worktree, context, function(ok, err)
      removing[path] = nil
      if not ok then
        finish_progress(handle, "Removal failed")
        notify("git_worktree_remove_failed", err)
        return
      end
      finish_progress(handle, ("Removed · %s"):format(worktree_name(worktree)))
      notify("git_worktree_removed", item_label(worktree))
      reopen()
    end, function(stage)
      report_progress(
        handle,
        stage == "remove"
            and ("Removing %s..."):format(worktree_name(worktree))
          or ("Checking %s..."):format(worktree_name(worktree))
      )
    end)
  end)
end

local function fetch(context, reopen)
  local handle = start_progress("Fetching all remotes...")
  if not handle then notify("git_worktree_fetching") end
  require("core.git.worktrees").fetch_async(context, function(ok, err)
    if not ok then
      finish_progress(handle, "Fetch failed")
      notify("git_worktree_fetch_failed", err)
      return
    end
    finish_progress(handle, "Remote branches refreshed")
    if not handle then notify("git_worktree_fetched") end
    reopen()
  end)
end

local function prune(context, reopen)
  local core = require("core.git.worktrees")
  local handle = start_progress("Checking prunable metadata...")
  if not handle then notify("git_worktree_prune_checking") end
  core.prune_preview_async(context, function(lines, err)
    if not lines then
      finish_progress(handle, "Prune check failed")
      notify("git_worktree_prune_failed", err)
      return
    end
    finish_progress(handle, #lines == 0 and "Nothing to prune" or "Dry-run ready")
    if #lines == 0 then
      notify("git_worktree_prune_empty")
      reopen()
      return
    end

    local confirmed = false
    Snacks.picker({
      source = "git_worktree_prune",
      title = "Worktree Prune Dry-run  <CR> review confirmation · <Esc> cancel",
      items = vim.tbl_map(function(line) return { text = line, line = line } end, lines),
      format = function(item) return { { item.line, "WarningMsg" } } end,
      preview = function(ctx)
        ctx.preview:set_title("Safe Prune Preview")
        ctx.preview:set_lines(vim.list_extend({
          "Git reports that only the metadata below is expired and prunable.",
          "No worktree directory or branch is force-deleted.",
          "",
        }, vim.deepcopy(lines)))
        vim.bo[ctx.buf].filetype = "git"
      end,
      confirm = function(picker)
        confirmed = true
        picker:close()
        vim.schedule(function()
          vim.ui.select({ "Prune metadata", "Cancel" }, {
            prompt = ("Apply this dry-run result to %d metadata entr%s?"):format(
              #lines,
              #lines == 1 and "y" or "ies"
            ),
          }, function(choice)
            if choice ~= "Prune metadata" then
              reopen()
              return
            end
            local prune_handle = start_progress("Pruning expired worktree metadata...")
            if not prune_handle then notify("git_worktree_pruning") end
            report_progress(prune_handle, "Rechecking dry-run...")
            core.prune_preview_async(context, function(current_lines, current_error)
              if not current_lines then
                finish_progress(prune_handle, "Prune recheck failed")
                notify("git_worktree_prune_failed", current_error)
                return
              end
              if not vim.deep_equal(current_lines, lines) then
                finish_progress(prune_handle, "Dry-run changed")
                notify("git_worktree_prune_changed")
                reopen()
                return
              end
              report_progress(prune_handle, "Pruning expired metadata...")
              core.prune_async(context, function(ok, result)
                if not ok then
                  finish_progress(prune_handle, "Prune failed")
                  notify("git_worktree_prune_failed", result)
                  return
                end
                finish_progress(prune_handle, "Pruned expired metadata")
                notify("git_worktree_pruned", ("%d entr%s"):format(
                  #lines,
                  #lines == 1 and "y" or "ies"
                ))
                reopen()
              end)
            end)
          end)
        end)
      end,
      on_close = function()
        if not confirmed then reopen() end
      end,
    })
  end)
end

local function status_badges(worktree)
  local status = {}
  if worktree.status_loading then
    status[#status + 1] = "checking"
  elseif worktree.status_error then
    status[#status + 1] = "status error"
  else
    status[#status + 1] = worktree.dirty and "dirty" or "clean"
    if (worktree.ahead or 0) > 0 then status[#status + 1] = "↑" .. worktree.ahead end
    if (worktree.behind or 0) > 0 then status[#status + 1] = "↓" .. worktree.behind end
  end
  return status
end

local function status_chunks(worktree)
  local chunks = {}
  local function add(text, highlight)
    if #chunks > 0 then chunks[#chunks + 1] = { " " } end
    chunks[#chunks + 1] = { text, highlight }
  end

  if worktree.primary then add("[primary]", "Special") end
  if require("core.workspace_tabs").find(worktree.path) and not worktree.current then
    add("[tab]", "DiagnosticInfo")
  end
  if worktree.locked then add("[locked]", "DiagnosticWarn") end
  if worktree.prunable then add("[prunable]", "DiagnosticWarn") end
  if worktree.status_loading then
    add("[checking]", "Comment")
  elseif worktree.status_error then
    add("[status?]", "DiagnosticWarn")
  else
    add(worktree.dirty and "[dirty]" or "[clean]", worktree.dirty and "DiagnosticWarn" or "DiagnosticOk")
    if (worktree.ahead or 0) > 0 then add("↑" .. worktree.ahead, "SnacksPickerGitAhead") end
    if (worktree.behind or 0) > 0 then add("↓" .. worktree.behind, "SnacksPickerGitBehind") end
  end
  return chunks
end

local function reason(value)
  if value == true then return "yes (Git supplied no reason)" end
  return tostring(value)
end

---Register and open the Git worktree picker.
function M.open()
  local security = require("core.workspace_security")
  if security.is_safe() then
    local core = require("core.git.worktrees")
    local primary, err = core.safe_primary()
    if not primary or primary == security.root then
      notify("workspace_action_blocked", err or "Git worktree management is disabled in Safe Mode")
      return
    end
    vim.ui.select({ primary }, {
      prompt = "Safe Mode · return to primary worktree?",
      format_item = function(path) return vim.fn.fnamemodify(path, ":~") end,
    }, function(path)
      if not path then return end
      local ok, jump_error = core.jump(path)
      if not ok then notify("git_worktree_jump_failed", jump_error) end
    end)
    return
  end
  if ensure_unfixed_window and not ensure_unfixed_window() then return end
  local core = require("core.git.worktrees")
  local context, err = core.context()
  if not context then
    notify("git_not_repo", err)
    return
  end

  local function reopen()
    vim.schedule(M.open)
  end

  local cancel_status = function() end
  local add_fetch_running = false
  local picker
  for _, worktree in ipairs(context.worktrees) do worktree.status_loading = true end

  local function render_status()
    if not picker or picker.closed then return end
    picker.list:update({ force = true })
    if picker.preview then picker.preview:show(picker, { force = true }) end
  end

  local function scan_status()
    cancel_status()
    cancel_status = core.statuses_async(context, function()
      render_status()
    end)
    render_status()
  end

  local function refresh_context()
    core.context_async(context.cwd, function(refreshed, refresh_error)
      if not refreshed then
        notify("git_not_repo", refresh_error)
        return
      end
      context = refreshed
      if not picker or picker.closed then return end
      picker:refresh()
      scan_status()
    end)
  end

  local function add_menu(active_picker)
    local choices = {
      { label = "Existing branch", run = function() use_existing(context) end },
      { label = "New branch", run = function() create_new(context) end },
    }
    active_picker:close()
    vim.schedule(function()
      vim.ui.select(choices, {
        prompt = "Add worktree: ",
        format_item = function(choice) return choice.label end,
      }, function(choice)
        if not choice then
          reopen()
          return
        end
        vim.schedule(choice.run)
      end)
    end)
  end

  local function fetch_before_add(active_picker)
    if add_fetch_running then return end
    add_fetch_running = true
    local progress = start_picker_progress(active_picker, "Fetching remotes...")
    core.fetch_async(context, function(ok, fetch_error)
      if not ok then
        add_fetch_running = false
        stop_picker_progress(progress)
        notify("git_worktree_fetch_failed", fetch_error)
        return
      end
      if not active_picker or active_picker.closed then
        add_fetch_running = false
        stop_picker_progress(progress)
        return
      end

      core.context_async(context.cwd, function(refreshed, refresh_error)
        add_fetch_running = false
        if not active_picker or active_picker.closed then
          stop_picker_progress(progress)
          return
        end
        if not refreshed then
          stop_picker_progress(progress)
          notify("git_worktree_fetch_failed", refresh_error)
          return
        end
        context = refreshed
        stop_picker_progress(progress)
        add_menu(active_picker)
      end)
    end)
  end

  local function maintenance_menu(active_picker)
    local choices = {
      { label = "Fetch remotes", run = function() fetch(context, reopen) end },
      { label = "Preview prune", run = function() prune(context, reopen) end },
    }
    active_picker:close()
    vim.schedule(function()
      vim.ui.select(choices, {
        prompt = "Worktree maintenance: ",
        format_item = function(choice) return choice.label end,
      }, function(choice)
        if not choice then
          reopen()
          return
        end
        vim.schedule(choice.run)
      end)
    end)
  end

  picker = Snacks.picker({
    source = "git_worktrees",
    title = "Git Worktrees  [?] keymaps",
    finder = function()
      local items = {}
      for _, worktree in ipairs(context.worktrees) do
        items[#items + 1] = {
          text = table.concat({
            worktree_name(worktree),
            branch_label(worktree),
            worktree.path,
            worktree.primary and "primary" or "",
            worktree.current and "current" or "",
          }, " "),
          worktree = worktree,
        }
      end
      return items
    end,
    format = function(item)
      local worktree = item.worktree
      local compact = require("core.git.display").compact
      local prefix = worktree.current and "● " or "  "
      local status = status_chunks(worktree)
      local formatted = {
        { prefix, worktree.current and "SnacksPickerGitBranchCurrent" or nil },
        { branch_label(worktree), "Special" },
      }
      if not worktree.primary then
        formatted[#formatted + 1] = {
          "  [" .. compact(worktree_name(worktree), 16) .. "]",
          "SnacksPickerGitBranch",
        }
      end
      if #status > 0 then
        formatted[#formatted + 1] = { "  " }
        vim.list_extend(formatted, status)
      end
      return formatted
    end,
    preview = function(ctx)
      local worktree = ctx.item and ctx.item.worktree
      if not worktree then return end
      local lines = {
        "Name:       " .. worktree_name(worktree),
        "Branch:     " .. branch_label(worktree),
        "Path:       " .. worktree.path,
        "HEAD:       " .. (worktree.head or "unknown"),
        "Role:       " .. (worktree.primary and "primary" or (worktree.current and "current" or "linked")),
        "",
        "Status:     " .. table.concat(status_badges(worktree), " · "),
      }
      if worktree.upstream then lines[#lines + 1] = "Upstream:   " .. worktree.upstream end
      if worktree.status_error then lines[#lines + 1] = "Status err: " .. worktree.status_error end
      if worktree.locked then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Locked:     " .. reason(worktree.locked)
      end
      if worktree.prunable then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Prunable:   " .. reason(worktree.prunable)
      end
      ctx.preview:set_title("Worktree Details")
      ctx.preview:set_lines(lines)
      vim.bo[ctx.buf].filetype = "git"
    end,
    confirm = function(picker, item)
      picker:close()
      vim.schedule(function()
        attach_tab(item and item.worktree, context)
      end)
    end,
    actions = {
      worktree_add_menu = {
        desc = "Worktree · Fetch, then add from existing or new branch",
        action = function(active_picker) fetch_before_add(active_picker) end,
      },
      worktree_maintenance_menu = {
        desc = "Worktree · Fetch remotes or preview prune",
        action = function(active_picker) maintenance_menu(active_picker) end,
      },
      worktree_add = {
        desc = "Worktree · Add from existing branch",
        action = function(picker)
          picker:close()
          vim.schedule(function() use_existing(context) end)
        end,
      },
      worktree_new = {
        desc = "Worktree · Create new branch and worktree",
        action = function(picker)
          picker:close()
          vim.schedule(function() create_new(context) end)
        end,
      },
      worktree_primary = {
        desc = "Worktree · Go to primary worktree",
        action = function(picker)
          picker:close()
          vim.schedule(function() jump(context.worktrees[1], context) end)
        end,
      },
      worktree_restore_session = {
        desc = "Worktree · Go and restore its session",
        action = function(picker, item)
          picker:close()
          vim.schedule(function()
            jump(item and item.worktree, context, { restore_session = true })
          end)
        end,
      },
      worktree_open_tab = {
        desc = "Worktree · Open or focus in a tcd tab",
        action = function(picker, item)
          picker:close()
          vim.schedule(function() open_tab(item and item.worktree, context) end)
        end,
      },
      worktree_fetch = {
        desc = "Worktree · Fetch all remotes and prune refs",
        action = function(picker)
          picker:close()
          vim.schedule(function() fetch(context, reopen) end)
        end,
      },
      worktree_prune = {
        desc = "Worktree · Preview and prune expired metadata",
        action = function(picker)
          picker:close()
          vim.schedule(function() prune(context, reopen) end)
        end,
      },
      worktree_refresh = {
        desc = "Worktree · Refresh worktrees and status",
        action = function() refresh_context() end,
      },
      worktree_remove = {
        desc = "Worktree · Remove clean inactive worktree",
        action = function(picker, item)
          picker:close()
          vim.schedule(function()
            remove(item and item.worktree, context, reopen)
          end)
        end,
      },
      worktree_keymaps = {
        desc = "Worktree · Toggle contextual keymap help",
        action = function(active_picker)
          git_help.toggle(active_picker, "Git Worktree Keymaps", help_entries)
        end,
      },
    },
    win = {
      input = {
        keys = {
          ["<C-a>"] = { "worktree_add_menu", mode = { "i", "n" } },
          ["<C-e>"] = { "worktree_remove", mode = { "i", "n" } },
          ["<C-o>"] = { "worktree_restore_session", mode = { "i", "n" } },
          ["<C-t>"] = { "worktree_open_tab", mode = { "i", "n" } },
          ["<C-r>"] = { "worktree_refresh", mode = { "i", "n" } },
          ["<C-x>"] = { "worktree_maintenance_menu", mode = { "i", "n" } },
          ["?"] = { "worktree_keymaps", mode = { "i", "n" } },
        },
      },
    },
    on_close = function(closed_picker)
      cancel_status()
      git_help.close(closed_picker)
    end,
  })
  scan_status()
  return picker
end

---@param opts? { ensure_unfixed_window?: function }
function M.setup(opts)
  ensure_unfixed_window = opts and opts.ensure_unfixed_window or nil
  vim.keymap.set("n", "<leader>gw", M.open, { desc = "Git Worktrees" })
  vim.api.nvim_create_user_command("GitWorktrees", M.open, { desc = "Open Git worktree manager" })
end

return M
