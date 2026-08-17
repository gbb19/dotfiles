local M = {}
local utils = require("core.notify")
local git_branches = require("core.git.branches")
local git_repo = require("core.git.repo")
local git_feature = require("core.git.feature")
local progress = require("plugins.diffview.progress")

local branch_cache = {}
local preview_timer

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

local function current_view()
  local ok, lib = pcall(require, "diffview.lib")
  return ok and lib.get_current_view() or nil
end

function M.open_command(command)
  local tabs = require("core.workspace_tabs")
  local tabpage = find_tab(tabs.root())
  if tabpage then
    vim.api.nvim_set_current_tabpage(tabpage)
    return current_view()
  end
  local progress_record = command:match("^DiffviewOpen") and progress.start() or nil
  require("plugins.diffview")
  local ok, err = pcall(function()
    tabs.with_transient("diffview", function() vim.cmd(command) end)
  end)
  if not ok then
    progress.finish(progress_record, "Failed to open")
    error(err, 0)
  end
  return current_view()
end

function M.open_line_history()
  local line = vim.api.nvim_win_get_cursor(0)[1]
  return M.open_command(("%d,%dDiffviewFileHistory --first-parent"):format(line, line))
end

function M.open_file_history()
  return M.open_command("DiffviewFileHistory --first-parent %")
end

function M.open_project_history()
  return M.open_command("DiffviewFileHistory --first-parent")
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

function M.toggle_highlight(bufnr)
  return require("plugins.diffview.review_highlights").toggle_buffer(bufnr)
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
  local root = git_repo.root()
  resolve_base(function(base)
    utils.notify("diffview_open_diff", base)
    local view = M.open_command("DiffviewOpen " .. base .. "...")
    if view and root then
      require("plugins.diffview.review_highlights").start(view, { root = root, base = base })
    end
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
  local root = git_repo.root()
  if not root then
    utils.notify("git_not_repo")
    return
  end

  local result, err = git_feature.resolve_line_commit(file, vim.api.nvim_win_get_cursor(0)[1])
  if not result then
    utils.notify(err)
    return
  end
  utils.notify(result.kind == "merge" and "git_open_merge" or "git_open_commit", result.detail)
  local view = M.open_command("DiffviewOpen " .. result.commit .. "^!")
  if view then
    require("plugins.diffview.review_highlights").start(view, {
      root = root,
      base = result.commit .. "^",
      base_mode = "revision",
    })
  end
end

M._find_tab = find_tab

return M
