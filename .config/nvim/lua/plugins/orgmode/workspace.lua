-- Workspace-safe Orgmode entry points.

local M = {}
local setup_done = false
local admission_pending = false
local utils = require("core.notify")
-- Native :tabnew appends the Org tab after any Diffview transient tabs. Keep
-- track of Org tabs so their close event can skip a transient tab selected by
-- Neovim's normal tab ordering without forcing a particular source tab.
local org_tabs = {}

local function notify(key, detail)
  utils.notify(key, detail, { title = "Orgmode" })
end

local function org_directory()
  return require("plugins.orgmode").directory()
end

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function is_within(path, root)
  local relative = vim.fs.relpath(root, path)
  return relative ~= nil
    and relative ~= ".."
    and not relative:match("^%.%.[/\\]")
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
      local opened, open_error = M.open_file(vim.fs.joinpath(root, "inbox.org"))
      if not opened then notify("orgmode_workspace_failed", tostring(open_error)) end
    end)
  end)
end

---@param path string
---@return boolean
---@return string|nil
function M.open_file(path)
  local root = normalize(org_directory())
  path = normalize(path)
  if not is_within(path, root) then return false, "Org file is outside ORG_DIRECTORY" end

  local tabs = require("core.workspace_tabs")
  local security = require("core.workspace_security")
  local target = tabs.find(root)
  local ok, err = pcall(function()
    if target then
      vim.api.nvim_set_current_tabpage(target)
    else
      vim.cmd("tabnew")
      target = vim.api.nvim_get_current_tabpage()
    end

    -- Give the native tab its own workspace identity before opening the file.
    -- Bufferline then keeps Org buffers out of the project tab's buffer list.
    local changed, cwd_error = security.set_tab_dir(root, root)
    if not changed then error(cwd_error) end
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    org_tabs[vim.api.nvim_tabpage_get_number(target)] = true
  end)
  if not ok then return false, tostring(err) end
  return true, nil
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

  require("plugins.orgmode.clipboard").setup(function(bufnr)
    return require("plugins.orgmode.loader").ensure_loaded(bufnr)
  end)

  vim.keymap.set("n", "<leader>oo", M.open, { desc = "Open Org Inbox" })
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

  vim.api.nvim_create_autocmd("TabClosed", {
    group = vim.api.nvim_create_augroup("OrgmodeWorkspaceReturn", { clear = true }),
    callback = function(args)
      local closed_number = tonumber(args.match)
      if not closed_number then return end

      local closed_org = org_tabs[closed_number] == true
      org_tabs[closed_number] = nil

      -- Tab numbers above the closed tab shift down by one. Keep pending Org
      -- markers aligned for sessions with more than one Org tab.
      local shifted = {}
      for number, marker in pairs(org_tabs) do
        if number > closed_number then shifted[number - 1] = marker else shifted[number] = marker end
      end
      org_tabs = shifted
      if not closed_org then return end

      local tabs = require("core.workspace_tabs")
      local current = vim.api.nvim_get_current_tabpage()
      if not tabs.is_transient(current) then return end

      -- Preserve Neovim's normal selection whenever it lands on a regular
      -- tab. If it lands on Diffview (or another transient), skip to its
      -- effective workspace parent; otherwise use any remaining workspace
      -- tab as a safe fallback. Do this in the close event itself so the
      -- transient tab is not rendered for an extra UI frame.
      local target = tabs.effective_workspace_tab(current)
      if not target then target = tabs.workspace_tabpages()[1] end
      if target and vim.api.nvim_tabpage_is_valid(target) then
        pcall(vim.api.nvim_set_current_tabpage, target)
      end
    end,
    desc = "Skip transient tabs after closing the Org workspace",
  })
end

return M
