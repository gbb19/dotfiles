-- Tab-local workspace registry used by trusted Git worktree tabs.

local M = {
  owner_root = nil,
}

local root_var = "workspace_security_root"
local cwd_var = "workspace_tab_cwd"
local label_var = "workspace_tab_label"
local workspace_for_path
local set_tab_dir

local function claim_blank_buffer(bufnr, root)
  if not root
    or not vim.api.nvim_buf_is_valid(bufnr)
    or not vim.bo[bufnr].buflisted
    or vim.bo[bufnr].buftype ~= ""
    or vim.api.nvim_buf_get_name(bufnr) ~= ""
  then
    return
  end
  local assigned = vim.b[bufnr].workspace_security_root
  if type(assigned) ~= "string" or assigned == "" then vim.b[bufnr].workspace_security_root = root end
end

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function get_var(tabpage, name)
  local ok, value = pcall(vim.api.nvim_tabpage_get_var, tabpage, name)
  return ok and type(value) == "string" and value ~= "" and value or nil
end

local function set_var(tabpage, name, value)
  vim.api.nvim_tabpage_set_var(tabpage, name, value)
end

local function label_for_root(root)
  if root == M.owner_root then return "primary" end
  local label = vim.fs.basename(root)
  local owner = M.owner_root and vim.fs.basename(M.owner_root) or ""
  local prefix = owner ~= "" and (owner .. "-") or ""
  if prefix ~= "" and vim.startswith(label, prefix) then label = label:sub(#prefix + 1) end
  return label ~= "" and label or "worktree"
end

local function tab_modified(tabpage, root)
  local visible = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    visible[vim.api.nvim_win_get_buf(win)] = true
  end
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_buf_is_loaded(bufnr)
      and vim.bo[bufnr].modified
      and (M.buffer_root(bufnr) == root or visible[bufnr])
    then
      return true
    end
  end
  return false
end

local function refresh_tab_names()
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    local root = M.root(tabpage)
    if root then
      local label = get_var(tabpage, label_var) or label_for_root(root)
      local name = label .. (tab_modified(tabpage, root) and " *" or "")
      if get_var(tabpage, "name") ~= name then set_var(tabpage, "name", name) end
    end
  end
end

local label_refresh_pending = false
local function refresh_labels()
  if label_refresh_pending then return end
  label_refresh_pending = true
  vim.schedule(function()
    label_refresh_pending = false
    refresh_tab_names()
    pcall(vim.cmd, "redrawtabline")
  end)
end

local function register_label(tabpage, root)
  local label = label_for_root(root)
  set_var(tabpage, label_var, label)
  set_var(tabpage, "name", label)
end

---@param root string
---@param opts? { workspace_for_path?: fun(path: string, current_root?: string): string, set_tab_dir?: function }
function M.initialize(root, opts)
  M.owner_root = normalize(root)
  workspace_for_path = opts and opts.workspace_for_path or workspace_for_path
  set_tab_dir = opts and opts.set_tab_dir or set_tab_dir
  local tabpage = vim.api.nvim_get_current_tabpage()
  set_var(tabpage, root_var, M.owner_root)
  set_var(tabpage, cwd_var, normalize(vim.fn.getcwd()))
  register_label(tabpage, M.owner_root)
  claim_blank_buffer(vim.api.nvim_get_current_buf(), M.owner_root)
end

---@param tabpage? integer
---@return string|nil
function M.root(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  return get_var(tabpage, root_var) or M.owner_root
end

---@param tabpage? integer
---@return string|nil
function M.cwd(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  return get_var(tabpage, cwd_var)
end

---@param tabpage integer
---@param root string
---@param cwd string
function M.register(tabpage, root, cwd)
  root = normalize(root)
  set_var(tabpage, root_var, root)
  set_var(tabpage, cwd_var, normalize(cwd))
  register_label(tabpage, root)
end

---@param tabpage? integer
---@return string|nil
function M.label(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  return get_var(tabpage, label_var)
end

---@param root string
---@return integer|nil
function M.find(root)
  root = normalize(root)
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if M.root(tabpage) == root then return tabpage end
  end
  return nil
end

---@param tabpage? integer
---@return boolean
function M.is_auxiliary(tabpage)
  local root = M.root(tabpage)
  return root ~= nil and M.owner_root ~= nil and root ~= M.owner_root
end

---@return boolean
function M.has_auxiliary_tabs()
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if M.is_auxiliary(tabpage) then return true end
  end
  return false
end

---@param bufnr integer
---@return string|nil
function M.buffer_root(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local assigned = vim.b[bufnr].workspace_security_root
  if type(assigned) == "string" and assigned ~= "" then return assigned end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" or name:match("^[%a][%w+.-]*://") then return nil end
  return workspace_for_path and workspace_for_path(name, M.root()) or nil
end

---@param bufnr integer
---@param tabpage? integer
---@return boolean
function M.buffer_belongs(bufnr, tabpage)
  local root = M.buffer_root(bufnr)
  if root ~= nil then return root == M.root(tabpage) end

  -- Unowned transient buffers are local only while they are visible in the
  -- requested tab. Hidden unnamed buffers must never leak across workspaces.
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return false end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.api.nvim_win_get_buf(win) == bufnr then return true end
  end
  return false
end

---@return boolean
function M.has_auxiliary_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted then
      local root = M.buffer_root(bufnr)
      if root and M.owner_root and root ~= M.owner_root then return true end
    end
  end
  return false
end

---@return boolean
function M.session_is_mixed()
  return M.has_auxiliary_tabs() or M.has_auxiliary_buffers()
end

local function changed()
  vim.schedule(function()
    refresh_tab_names()
    pcall(vim.cmd, "redrawtabline")
    local ok, lualine = pcall(require, "lualine")
    if ok then pcall(lualine.refresh) end
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "WorkspaceTabChanged" })
  end)
end

local function cleanup_orphan_buffers()
  local modified = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted then
      local root = M.buffer_root(bufnr)
      local visible = #(vim.fn.win_findbuf(bufnr) or {}) > 0
      if root and root ~= M.owner_root and not M.find(root) and not visible then
        if vim.bo[bufnr].modified then
          modified = modified + 1
        else
          pcall(vim.api.nvim_buf_delete, bufnr, { force = false })
        end
      end
    end
  end
  if modified > 0 then
    require("core.notify").notify(
      "worktree_buffers_kept",
      ("%d modified worktree buffer%s kept; session autosave remains paused"):format(
        modified,
        modified == 1 and " was" or "s were"
      ),
      { title = "Worktree Tabs" }
    )
  end
end

---@param root string
---@param cwd string
---@param opts? { dashboard?: boolean }
---@return boolean
---@return string|nil
---@return integer|nil
function M.open(root, cwd, opts)
  root, cwd = normalize(root), normalize(cwd)
  if vim.fn.isdirectory(root) ~= 1 or vim.fn.isdirectory(cwd) ~= 1 then
    return false, "target worktree directory does not exist", nil
  end

  local existing = M.find(root)
  if existing then
    vim.api.nvim_set_current_tabpage(existing)
    if not set_tab_dir then return false, "workspace tab security is not initialized", nil end
    local ok, err = set_tab_dir(cwd, root)
    if not ok then return false, err, nil end
    M.register(existing, root, cwd)
    changed()
    return true, nil, existing
  end

  local source = vim.api.nvim_get_current_tabpage()
  if not M.session_is_mixed() then
    local auto_session = package.loaded["auto-session"]
    if type(auto_session) == "table" and type(auto_session.auto_save_session) == "function" then
      local saved, save_error = pcall(auto_session.auto_save_session)
      if not saved then return false, tostring(save_error), nil end
    end
  end
  local created
  local ok, err = xpcall(function()
    vim.cmd("tabnew")
    created = vim.api.nvim_get_current_tabpage()
    M.register(created, root, cwd)
    local placeholder = vim.api.nvim_get_current_buf()
    vim.b[placeholder].workspace_security_root = root
    vim.b[placeholder].workspace_tab_placeholder = true
    -- Bufferline is normally file-lazy. Worktree tabs can be opened directly
    -- from the dashboard, so load it here and restore the shared tabline.
    pcall(require, "plugins.bufferline")
    vim.o.showtabline = 2
    if not set_tab_dir then error("workspace tab security is not initialized") end
    local changed_cwd, cwd_error = set_tab_dir(cwd, root)
    if not changed_cwd then error(cwd_error) end
    if not opts or opts.dashboard ~= false then
      local snacks_ok, snacks = pcall(require, "snacks")
      if snacks_ok and snacks.dashboard and type(snacks.dashboard.open) == "function" then
        -- A manual dashboard defaults to a floating window with a backdrop.
        -- Reuse this tab's normal placeholder window instead so opening a file
        -- cannot leave the placeholder exposed as a one-line split underneath.
        snacks.dashboard.open({ buf = placeholder, win = vim.api.nvim_get_current_win() })
      end
    end
  end, debug.traceback)
  if not ok then
    if created and vim.api.nvim_tabpage_is_valid(created) then
      pcall(vim.api.nvim_set_current_tabpage, created)
      pcall(vim.cmd, "tabclose!")
    end
    if vim.api.nvim_tabpage_is_valid(source) then pcall(vim.api.nvim_set_current_tabpage, source) end
    return false, tostring(err), nil
  end
  changed()
  return true, nil, created
end

---@param opts? { security?: table }
function M.setup(opts)
  require("core.workspace_tab_session").setup({
    tabs = M,
    security = opts and opts.security,
    close = require("core.workspace_tab_close"),
  })
  local group = vim.api.nvim_create_augroup("WorkspaceTabs", { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(args)
      local root = M.root()
      claim_blank_buffer(args.buf, root)
      if vim.b[args.buf].workspace_tab_placeholder == true
        or not vim.bo[args.buf].buflisted
        or vim.bo[args.buf].buftype ~= ""
        or M.buffer_root(args.buf) ~= root
      then
        return
      end
      vim.schedule(function()
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_valid(bufnr)
            and vim.b[bufnr].workspace_tab_placeholder == true
            and M.buffer_root(bufnr) == root
            and #(vim.fn.win_findbuf(bufnr) or {}) == 0
          then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
          end
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = changed,
  })
  vim.api.nvim_create_autocmd({ "BufModifiedSet", "BufAdd", "BufDelete", "BufWipeout" }, {
    group = group,
    callback = refresh_labels,
    desc = "Refresh worktree tab labels and modified markers",
  })
  vim.api.nvim_create_autocmd("TabClosed", {
    group = group,
    callback = function()
      vim.schedule(function()
        cleanup_orphan_buffers()
        changed()
      end)
    end,
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function() require("core.workspace_tab_close").on_cmdline_leave(M) end,
    desc = "Guard :q when it would close an auxiliary worktree tab",
  })
end

return M
