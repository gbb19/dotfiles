-- Git branch picker UI.

local M = {}
local preview_timer = nil

--- Register the Git branch picker mapping.
--- @param opts { ensure_unfixed_window: function }
function M.setup(opts)
  local function open_branches(picker_opts)
    if not require("core.workspace_security").require_trusted("Git branches") then return end
    if not opts.ensure_unfixed_window() then return end
    picker_opts = picker_opts or {}
    local git_branches = require("core.git.branches")
    local worktrees = require("core.git.worktrees")
    local worktree_context = worktrees.context()

    Snacks.picker(vim.tbl_deep_extend("force", {
      source = "git_branches",
      title = "Git Branches  [WT] Enter switches worktree",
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
    }, picker_opts))
  end

  vim.keymap.set("n", "<leader>gc", function()
    open_branches()
  end, { desc = "Git Branches (Checkout or Switch Worktree)" })
end

return M
