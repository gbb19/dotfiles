-- Workspace-safe Orgmode entry points.

local M = {}
local setup_done = false
local admission_pending = false
local utils = require("core.notify")

local function notify(key, detail)
  utils.notify(key, detail, { title = "Orgmode" })
end

local function org_directory()
  return require("plugins.orgmode").directory()
end

local function admit_org_root(callback)
  local security = require("core.workspace_security")
  local root = org_directory()

  if vim.fn.isdirectory(root) ~= 1 then
    notify("orgmode_directory_missing", root)
    return
  end
  if security.is_safe() then
    notify("workspace_action_blocked", "Orgmode is blocked in Workspace Safe Mode")
    return
  end
  if admission_pending then return end

  local function continue_open()
    if not security.is_root_trusted(root) then
      local admitted, admission_error = security.admit_root(root, { once = true })
      if not admitted then
        notify("orgmode_workspace_admit_failed", tostring(admission_error))
        return
      end
    end
    if callback then callback(root) end
  end

  if security.is_root_trusted(root) then
    continue_open()
    return
  end

  -- ORG_DIRECTORY is an explicit user configuration and is already handled
  -- as a personal notes root by workspace security. Once the active project
  -- itself is trusted, admit this configured root for the current session
  -- without adding another prompt to every Org entry point.
  local personal_root = type(security.personal_root) == "function" and security.personal_root() or nil
  if security.is_trusted() and personal_root == root then
    continue_open()
    return
  end

  admission_pending = true
  vim.ui.select({ "Open Org workspace", "Cancel" }, {
    prompt = "Trust configured Org directory for this Neovim process?",
  }, function(choice)
    admission_pending = false
    if choice == "Open Org workspace" then continue_open() end
  end)
end

local function ensure_then(callback, bufnr)
  local loader = require("plugins.orgmode.loader")
  local orgmode, err = loader.ensure_loaded(bufnr)
  if not orgmode then
    notify("orgmode_load_failed", tostring(err))
    return
  end
  callback(orgmode)
end

local function refresh_agenda_files(orgmode, callback)
  local files = orgmode and orgmode.files
  if not files or type(files.load) ~= "function" then
    callback()
    return
  end

  local ok, promise = pcall(files.load, files, true)
  if not ok or not promise or type(promise.next) ~= "function" then
    callback()
    return
  end

  promise:next(function()
    callback()
  end, function(err)
    notify("orgmode_workspace_failed", tostring(err))
    callback()
  end)
end

function M.open()
  ensure_then(function()
    admit_org_root(function(root)
      local ok, err = pcall(function()
        vim.cmd("tabnew")
        -- Give the native tab its own workspace identity before opening the
        -- file. Bufferline filters buffers by this tab-local root; without
        -- it, inbox.org is attributed to the project tab that launched it.
        local security = require("core.workspace_security")
        local changed, cwd_error = security.set_tab_dir(root, root)
        if not changed then error(cwd_error) end
        vim.cmd("edit " .. vim.fn.fnameescape(vim.fs.joinpath(root, "inbox.org")))
      end)
      if not ok then notify("orgmode_workspace_failed", tostring(err)) end
    end)
  end)
end

function M.agenda()
  ensure_then(function(orgmode)
    admit_org_root(function()
      refresh_agenda_files(orgmode, function()
        vim.schedule(function() vim.cmd("Org agenda") end)
      end)
    end)
  end)
end

function M.capture()
  ensure_then(function()
    admit_org_root(function()
      vim.schedule(function() vim.cmd("Org capture") end)
    end)
  end)
end

function M.setup()
  if setup_done then return end
  setup_done = true

  vim.keymap.set("n", "<leader>oo", M.open, { desc = "Open Org Inbox (New Tab)" })
  vim.keymap.set("n", "<leader>oa", M.agenda, { desc = "Org Agenda" })
  vim.keymap.set("n", "<leader>oc", M.capture, { desc = "Org Capture" })

  vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = vim.api.nvim_create_augroup("OrgmodeLoader", { clear = true }),
    pattern = "*.org",
    callback = function(args)
      local _, err = require("plugins.orgmode.loader").ensure_loaded(args.buf)
      if err
        and err ~= "buffer is outside the active workspace"
        and err ~= "workspace is not trusted"
      then
        notify("orgmode_load_failed", err)
      end
    end,
  })
end

return M
