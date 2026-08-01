if not require("core.workspace_security").require_trusted("Project sessions") then return end
local restore_worktree_session = require("core.git.worktrees").take_session_restore_request()
local session_guard = require("core.session_guard")

-- Add auto-session using built-in vim.pack
vim.pack.add({ "https://github.com/rmagatti/auto-session" })

local ok, auto_session = pcall(require, "auto-session")
if ok then
  auto_session.setup({
    log_level = "error",
    enabled = true,
    auto_save = true,
    auto_restore = false, -- Disable auto-restore so Dashboard/Splash screen shows first
    continue_restore_on_error = true,
    restore_error_handler = function(error_msg)
      -- Sessions written before terminals were excluded can contain an
      -- unrestorable `setlocal buftype=terminal` line. The retry with
      -- `silent!` restores the remaining windows; keeping autosave enabled
      -- rewrites the session without that stale terminal on the next save.
      if type(error_msg) == "string"
        and error_msg:find("E474: Invalid argument: buftype=terminal", 1, true)
      then
        vim.notify_once(
          "Skipped a stale terminal while restoring this session; it will be repaired on the next save",
          vim.log.levels.WARN,
          { title = "Auto Session" }
        )
        return true
      end
      return auto_session.default_restore_error_handler(error_msg)
    end,
    -- Save sessions in Neovim's standard data directory (keeps project clean)
    root_dir = vim.fn.stdpath("data") .. "/sessions/",
    auto_create = vim.fn.argc() == 0, -- Don't create/overwrite session when opening specific files
    -- Disable git branch specific sessions (keep it simple per-directory)
    git_use_branch_name = false,
    -- Avoid creating a session when the dashboard is the only open UI.
    bypass_save_filetypes = {
      "snacks_dashboard",
    },
    -- Remove transient plugin buffers before writing an otherwise valid session.
    close_filetypes_on_save = {
      "checkhealth",
      "gitcommit",
      "gitrebase",
      "diffview",
      "DiffviewFiles",
      "DiffviewFileHistory",
      "qf",
      "snacks_picker",
      "snacks_input",
      "oil",
      "overseer_list",
      "database_result",
      "database_explain",
      "kulala_ui",
      "kulala_result",
      "kulala_example",
      "kulala_ws_input",
    },
    pre_save_cmds = {
      session_guard.pre_save,
      function()
        -- Wipe out generated result buffers before saving a file-oriented session.
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          local filetype = vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype or ""
          if
            filetype == "database_result"
            or filetype == "database_explain"
            or filetype == "kulala_result"
            or filetype == "kulala_example"
          then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
          end
        end
      end,
    },
    pre_restore_cmds = {
      session_guard.pre_restore,
    },
    post_restore_cmds = {
      function()
        -- Restore pinned buffers in bufferline after session restore
        local g_ok, groups = pcall(require, "bufferline.groups")
        if g_ok and groups then
          pcall(function()
            local pinned = vim.g.BufferlinePinnedBuffers
            if pinned and pinned ~= "" then
              local manual_groupings = vim.split(pinned, ",") or {}
              for _, path in ipairs(manual_groupings) do
                local buf_id = vim.fn.bufnr(path)
                if buf_id ~= -1 then
                  groups.add_element("pinned", { id = buf_id })
                end
              end
            end
          end)
        end
      end,
    },
  })

  -- Keymaps for manual session management
  vim.keymap.set("n", "<leader>sr", function()
    require("core.workspace_tab_session").restore_or_auto_session({ session_guard = session_guard })
  end, { desc = "Restore Session (Current Directory)" })
  vim.keymap.set("n", "<leader>ss", function()
    if session_guard.require_isolated("Session search") then vim.cmd("AutoSession search") end
  end, { desc = "Search / Load Session" })

  if restore_worktree_session then
    -- The request includes the canonical target cwd and was consumed above, so
    -- it cannot restore again after a later manual restart.
    vim.schedule(function() auto_session.restore_session() end)
  end
end
