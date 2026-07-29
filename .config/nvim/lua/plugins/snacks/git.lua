-- Git branch picker UI.

local M = {}
local preview_timer = nil
local ensure_unfixed_window = nil

local function worktree_status(worktree)
  if worktree.status_loading then return "checking", "Comment" end
  if worktree.status_error then return "status?", "DiagnosticWarn" end
  if worktree.dirty then return "dirty", "DiagnosticWarn" end
  return "clean", "DiagnosticOk"
end

---Open the Git branch picker.
---@param picker_opts? table
---@return snacks.Picker|nil
function M.open(picker_opts)
  if not require("core.workspace_security").require_trusted("Git branches") then return end
  if ensure_unfixed_window and not ensure_unfixed_window() then return end
  picker_opts = picker_opts or {}
  local git_branches = require("core.git.branches")
  local worktrees = require("core.git.worktrees")
  local worktree_context = worktrees.context()
  local cancel_status = function() end
  local refresh_generation = 0
  local picker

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

  local function refresh()
    refresh_generation = refresh_generation + 1
    local generation = refresh_generation
    cancel_status()
    worktrees.context_async(vim.fn.getcwd(), function(refreshed)
      if generation ~= refresh_generation or not picker or picker.closed then return end
      worktree_context = refreshed
      mark_loading()
      picker:refresh()
      scan_status()
    end)
  end

  mark_loading()
  local config = vim.tbl_deep_extend("force", {
      source = "git_branches",
      title = "Git Branches  [WT] Enter switches worktree · <M-r> refresh",
      finder = function(_, ctx)
        local root = ctx:git_root()
        local branches = git_branches.list(root)
        if worktree_context then
          git_branches.attach_worktrees(branches, worktree_context.worktrees)
        end
        return ctx.filter:filter(branches)
      end,
      format = function(item)
        local align = Snacks.picker.util.align
        local formatted = {}
        if item.current then
          table.insert(formatted, { align("* ", 2), "SnacksPickerGitBranchCurrent" })
        else
          table.insert(formatted, { align("  ", 2) })
        end
        table.insert(formatted, { item.branch, "SnacksPickerGitBranch" })

        if not item.is_remote then
          local status = {}
          if item.ahead then
            table.insert(status, { "↑" .. item.ahead, "SnacksPickerGitAhead" })
          end
          if item.behind then
            if #status > 0 then table.insert(status, { " " }) end
            table.insert(status, { "↓" .. item.behind, "SnacksPickerGitBehind" })
          end
          if item.gone then
            table.insert(status, { "[gone]", "SnacksPickerGitGone" })
          end
          if item.worktree then
            if #status > 0 then table.insert(status, { " " }) end
            local kind = item.worktree.primary and "primary" or "WT"
            table.insert(status, { "[" .. kind .. "]", "Special" })
            local state, highlight = worktree_status(item.worktree)
            table.insert(status, { " " })
            table.insert(status, { "[" .. state .. "]", highlight })
          end
          if #status > 0 then
            table.insert(formatted, { " " })
            vim.list_extend(formatted, status)
          end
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
              "git", "-c", "core.quotepath=false", "--no-pager",
              "log", "-n", "15", "--stat", ctx.item.branch,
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
            if not ok then
              require("core.notify").notify("git_worktree_jump_failed", err, { title = "Git Branches" })
            end
          end)
          return
        end
        -- A checkout can replace the repository's entire file set. Cached
        -- static picker items would otherwise point at paths from the branch
        -- we just left.
        require("plugins.snacks.resume").clear({ "files", "grep" })
        require("snacks.picker.actions").git_checkout(picker, item)
      end,
      actions = {
        git_branches_refresh = {
          desc = "Refresh branches and worktree status",
          action = refresh,
        },
      },
      win = {
        input = {
          keys = {
            ["<M-r>"] = { "git_branches_refresh", mode = { "i", "n" } },
          },
        },
      },
    }, picker_opts)

  local configured_on_close = config.on_close
  config.on_close = function(closed_picker)
    refresh_generation = refresh_generation + 1
    cancel_status()
    if configured_on_close then configured_on_close(closed_picker) end
  end
  picker = Snacks.picker(config)
  scan_status()
  return picker
end

--- Register the Git branch picker mapping.
--- @param opts { ensure_unfixed_window: function }
function M.setup(opts)
  ensure_unfixed_window = opts.ensure_unfixed_window
  vim.keymap.set("n", "<leader>gc", function()
    M.open()
  end, { desc = "Git Branches (Checkout or Switch Worktree)" })
end

return M
