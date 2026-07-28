local M = {}
local ensure_unfixed_window = nil
local removing = {}
local creating = {}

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

local function jump(worktree, context)
  if not worktree then return end
  local core = require("core.git.worktrees")
  local ok, err = core.jump(core.workspace_path(worktree, context))
  if not ok then notify("git_worktree_jump_failed", err) end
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
  vim.ui.input({ prompt = "New branch from HEAD: " }, function(branch)
    if not branch or vim.trim(branch) == "" then return end
    with_worktree_name(context, function(name)
      add(branch, context, { mode = "new", name = name })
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

  Snacks.picker({
    source = "git_worktrees",
    title = "Git Worktrees  <M-a> branch · <M-n> new · <M-d> remove · <M-p> primary",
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
      local prefix = worktree.current and "● " or "  "
      local status = {}
      if worktree.primary then status[#status + 1] = "primary" end
      if worktree.locked then status[#status + 1] = "locked" end
      if worktree.prunable then status[#status + 1] = "prunable" end
      local relative = vim.fs.relpath(context.primary, worktree.path) or worktree.path
      local formatted = {
        { prefix, worktree.current and "SnacksPickerGitBranchCurrent" or nil },
        { worktree_name(worktree), "SnacksPickerGitBranch" },
        { "  " .. branch_label(worktree), "Special" },
        { "  " .. relative, "Comment" },
      }
      if #status > 0 then formatted[#formatted + 1] = { "  [" .. table.concat(status, ", ") .. "]", "Special" } end
      return formatted
    end,
    confirm = function(picker, item)
      picker:close()
      vim.schedule(function()
        jump(item and item.worktree, context)
      end)
    end,
    actions = {
      worktree_add = {
        desc = "Add worktree from existing branch",
        action = function(picker)
          picker:close()
          vim.schedule(function() use_existing(context) end)
        end,
      },
      worktree_new = {
        desc = "Create new branch and worktree",
        action = function(picker)
          picker:close()
          vim.schedule(function() create_new(context) end)
        end,
      },
      worktree_primary = {
        desc = "Go to primary worktree",
        action = function(picker)
          picker:close()
          vim.schedule(function() jump(context.worktrees[1], context) end)
        end,
      },
      worktree_remove = {
        desc = "Remove worktree",
        action = function(picker, item)
          picker:close()
          vim.schedule(function()
            remove(item and item.worktree, context, reopen)
          end)
        end,
      },
    },
    win = {
      input = {
        keys = {
          ["<M-a>"] = { "worktree_add", mode = { "i", "n" } },
          ["<M-d>"] = { "worktree_remove", mode = { "i", "n" } },
          ["<M-n>"] = { "worktree_new", mode = { "i", "n" } },
          ["<M-p>"] = { "worktree_primary", mode = { "i", "n" } },
        },
      },
    },
  })
end

---@param opts? { ensure_unfixed_window?: function }
function M.setup(opts)
  ensure_unfixed_window = opts and opts.ensure_unfixed_window or nil
  vim.keymap.set("n", "<leader>gw", M.open, { desc = "Git Worktrees" })
  vim.api.nvim_create_user_command("GitWorktrees", M.open, { desc = "Open Git worktree manager" })
end

return M
