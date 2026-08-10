-- Git log picker actions.

local M = {}

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Git Log" })
end

---@param source "git_log_line"|"git_log_file"
---@return snacks.Picker|nil
local function open(source)
  if not require("core.workspace_security").require_trusted("Git commit checkout") then return end

  local operation_running = false
  local picker

  local function checkout_commit(_, item)
    if not item or not item.commit then
      notify("git_commit_checkout_failed", "select a commit first")
      return
    end
    if operation_running then
      notify("git_commit_checkout_failed", "another commit operation is already running")
      return
    end

    vim.ui.select({ "Checkout commit", "Cancel" }, {
      prompt = ("Checkout %s in detached HEAD?"):format(item.commit),
    }, function(choice)
      if choice ~= "Checkout commit" or not picker or picker.closed then return end
      operation_running = true
      picker:close()

      local root = item.cwd or vim.fn.getcwd()
      require("core.git.branches").checkout_commit_async(item.commit, root, function(ok, err, commit)
        operation_running = false
        if not ok then
          notify("git_commit_checkout_failed", err)
          return
        end
        require("plugins.snacks.resume").clear({ "files", "grep" })
        notify("git_commit_checked_out", vim.trim(commit):sub(1, 12))
        require("plugins.snacks.dashboard_git").refresh_if_visible()
        -- A checked-out commit may delete the currently open file. Suppress
        -- E211 from checktime so the next keypress is not trapped by a
        -- file-change error prompt.
        pcall(vim.cmd, "silent! checktime")
        local lualine_ok, lualine = pcall(require, "lualine")
        if lualine_ok then pcall(lualine.refresh) end
      end)
    end)
  end

  picker = Snacks.picker[source]({
    actions = {
      git_commit_checkout = {
        desc = "Git Log · Checkout selected commit (detached HEAD) [Ctrl-X]",
        action = checkout_commit,
      },
    },
    win = {
      input = {
        keys = {
          ["<C-x>"] = { "git_commit_checkout", mode = { "i", "n" } },
        },
      },
    },
  })
  return picker
end

function M.open_line()
  return open("git_log_line")
end

function M.open_file()
  return open("git_log_file")
end

return M
