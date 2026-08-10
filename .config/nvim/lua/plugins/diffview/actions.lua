local M = {}
local utils = require("core.notify")
local git_branches = require("core.git.branches")
local git_repo = require("core.git.repo")
local git_feature = require("core.git.feature")

local branch_cache = {}
local preview_timer
local pending_progress

local function report_progress(record, message)
  if not record or not record.handle then return end
  pcall(function() record.handle:report({ message = message }) end)
end

local function finish_progress(record, message)
  if not record or record.done then return end
  record.done = true
  if pending_progress == record then pending_progress = nil end
  if record.timer then pcall(vim.fn.timer_stop, record.timer) end
  if record.handle then
    pcall(function()
      record.handle:report({ message = message })
      record.handle:finish()
    end)
  end
end

local function start_progress()
  if pending_progress then return pending_progress end

  pcall(require, "plugins.fidget")
  local ok, progress = pcall(require, "fidget.progress")
  if not ok or not progress.handle or type(progress.handle.create) ~= "function" then return nil end

  local created, handle = pcall(progress.handle.create, {
    title = "Diffview",
    message = "Preparing Git diff...",
    lsp_client = { name = "Diffview" },
  })
  if not created then return nil end

  local record = { handle = handle, done = false }
  pending_progress = record
  record.timer = vim.fn.timer_start(30000, function()
    vim.schedule(function() finish_progress(record, "Still loading") end)
  end)
  vim.schedule(function() pcall(vim.cmd, "redraw") end)
  return pending_progress
end

---Attach the progress lifecycle to the Diffview that is opening.
---@param view table
function M.attach_progress(view)
  local record = pending_progress
  if not record then return end
  pending_progress = nil
  record.view = view
  report_progress(record, "Reading changed files...")

  if view.emitter and type(view.emitter.once) == "function" then
    view.emitter:once("files_updated", function(_, files)
      local count
      if files and type(files.len) == "function" then
        local ok, value = pcall(files.len, files)
        if ok then count = value end
      end
      vim.schedule(function()
        finish_progress(record, count and ("Ready · %d files"):format(count) or "Ready")
      end)
    end)
    view.emitter:once("view_closed", function()
      vim.schedule(function() finish_progress(record, "Closed") end)
    end)
  else
    finish_progress(record, "Ready")
  end

end

local function cache_key()
  return (git_repo.root() or vim.fn.getcwd())
    .. ":"
    .. (git_repo.current_branch() or "HEAD")
end

local function find_tab(root)
  local tabs = require("core.workspace_tabs")
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if not tabs.is_transient(tabpage)
      or tabs.kind(tabpage) ~= "diffview"
      or tabs.root(tabpage) ~= root
    then
      goto continue
    end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
      if vim.bo[vim.api.nvim_win_get_buf(win)].filetype:match("^Diffview") then
        return tabpage
      end
    end
    ::continue::
  end
end

function M.open_command(command)
  local tabs = require("core.workspace_tabs")
  local tabpage = find_tab(tabs.root())
  if tabpage then
    vim.api.nvim_set_current_tabpage(tabpage)
    return
  end
  local progress = command:match("^DiffviewOpen") and start_progress() or nil
  require("plugins.diffview")
  local ok, err = pcall(function()
    tabs.with_transient("diffview", function() vim.cmd(command) end)
  end)
  if not ok then
    finish_progress(progress, "Failed to open")
    error(err, 0)
  end
end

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
    target = workspace and find_tab(tabs.root(workspace)) or nil
  end
  if not target then return false end

  local parent = tabs.parent(target) or tabs.effective_workspace_tab(target)
  if current ~= target then vim.api.nvim_set_current_tabpage(target) end

  require("plugins.diffview")
  local ok, err = pcall(vim.cmd, "DiffviewClose")
  if not ok then
    utils.notify("diffview_action_failed", err)
    if vim.api.nvim_tabpage_is_valid(current) then vim.api.nvim_set_current_tabpage(current) end
    return false
  end
  branch_cache[cache_key()] = nil

  -- Diffview owns the child tab and normally removes it synchronously.  The
  -- scheduled focus makes the contract explicit and also handles versions
  -- that finish tab cleanup on the next event-loop turn.
  if parent and vim.api.nvim_tabpage_is_valid(parent) then
    vim.schedule(function()
      if vim.api.nvim_tabpage_is_valid(parent) then
        vim.api.nvim_set_current_tabpage(parent)
      end
    end)
  end
  return true
end

function M.reset_base()
  branch_cache[cache_key()] = nil
  utils.notify("diffview_cache_cleared")
end

local function format_branch(item)
  local align = Snacks.picker.util.align
  local result = {
    item.current
        and { align("* ", 2), "SnacksPickerGitBranchCurrent" }
      or { align("  ", 2) },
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

local function resolve_base(callback)
  local key = cache_key()
  if branch_cache[key] then
    callback(branch_cache[key])
    return
  end

  local ok, snacks = pcall(require, "snacks")
  if not ok or not snacks.picker then
    vim.ui.input({ prompt = "Base branch: ", default = "origin/" }, function(input)
      if not input or input == "" then return end
      branch_cache[key] = input
      callback(input)
    end)
    return
  end

  snacks.picker({
    source = "git_branches",
    title = "Select Base Branch for Diff",
    finder = function(_, ctx)
      return ctx.filter:filter(git_branches.list(ctx:git_root()))
    end,
    format = format_branch,
    preview = function(ctx)
      if not ctx.item or not ctx.item.branch then return end
      ctx.preview:set_title("Branch: " .. ctx.item.branch)
      if preview_timer then
        pcall(vim.uv.timer_stop, preview_timer)
        preview_timer = nil
      end
      preview_timer = vim.defer_fn(function()
        if ctx.picker and not ctx.picker.closed and ctx.buf and vim.api.nvim_buf_is_valid(ctx.buf) then
          local command = {
            "git", "-c", "core.quotepath=false", "--no-pager",
            "log", "-n", "15", "--stat", ctx.item.branch,
          }
          pcall(require("snacks.picker.preview").cmd, command, ctx, { ft = "git" })
        end
      end, 80)
    end,
    confirm = function(picker, item)
      picker:close()
      if item and item.branch then
        branch_cache[key] = item.branch
        callback(item.branch)
      end
    end,
  })
end

function M.open_branch_diff()
  resolve_base(function(base)
    utils.notify("diffview_open_diff", base)
    M.open_command("DiffviewOpen " .. base .. "...")
  end)
end

function M.open_branch_history()
  resolve_base(function(base)
    utils.notify("diffview_open_history", base)
    M.open_command(string.format("DiffviewFileHistory --first-parent %s..HEAD %%", base))
  end)
end

function M.open_line_feature_diff()
  local bufnr = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  if file == "" or vim.bo[bufnr].buftype ~= "" then
    utils.notify("buffer_no_name")
    return
  end
  if not git_repo.root() then
    utils.notify("git_not_repo")
    return
  end

  local result, err = git_feature.resolve_line_commit(file, vim.api.nvim_win_get_cursor(0)[1])
  if not result then
    utils.notify(err)
    return
  end
  utils.notify(result.kind == "merge" and "git_open_merge" or "git_open_commit", result.detail)
  M.open_command("DiffviewOpen " .. result.commit .. "^!")
end

M._find_tab = find_tab

return M
