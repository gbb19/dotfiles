-- Tab-local workspace registry used by trusted Git worktree tabs.

local M = {
  owner_root = nil,
}

local root_var = "workspace_security_root"
local cwd_var = "workspace_tab_cwd"
local label_var = "workspace_tab_label"
local role_var = "workspace_tab_role"
local parent_var = "workspace_tab_parent"
local kind_var = "workspace_tab_kind"
local workspace_for_path
local set_tab_dir
local pending_transient
local changed
local registered_workspace_roots = {}
local previous_workspace_tab
local active_workspace_tab
local workspace_active_focus = {}

local function pack(...) return { n = select("#", ...), ... } end

local function claim_blank_buffer(bufnr, root)
  if
    not root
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

local function get_value_var(tabpage, name)
  local ok, value = pcall(vim.api.nvim_tabpage_get_var, tabpage, name)
  return ok and value or nil
end

local function get_var(tabpage, name)
  local value = get_value_var(tabpage, name)
  return type(value) == "string" and value ~= "" and value or nil
end

local function set_var(tabpage, name, value) vim.api.nvim_tabpage_set_var(tabpage, name, value) end

local function git_primary_root(root)
  -- The process owner can itself be a linked worktree.  In that case its
  -- basename is not the repository prefix used by sibling worktrees.
  local ok, worktrees = pcall(require, "core.git.worktrees")
  if not ok or type(worktrees.safe_primary) ~= "function" then return nil end
  local primary = select(1, worktrees.safe_primary(root))
  return type(primary) == "string" and primary ~= "" and normalize(primary) or nil
end

local function label_for_root(root)
  if root == M.owner_root then return "primary" end
  local label = vim.fs.basename(root)
  local reference_root = git_primary_root(root)
  if reference_root == root then
    -- A primary checkout has no repository prefix of its own.  Use the
    -- launch worktree's Git primary so sibling labels remain consistent.
    reference_root = git_primary_root(M.owner_root) or M.owner_root
  end
  reference_root = reference_root or M.owner_root
  local owner = reference_root and vim.fs.basename(reference_root) or ""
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
    if
      vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_buf_is_loaded(bufnr)
      and vim.bo[bufnr].modified
      -- Picker input/list/preview buffers are visible in the workspace tab,
      -- but their transient state must not mark the workspace as modified.
      and vim.bo[bufnr].buftype == ""
      and vim.bo[bufnr].filetype ~= "snacks_picker_preview"
      and (M.buffer_root(bufnr) == root or visible[bufnr])
    then
      return true
    end
  end
  return false
end

local function refresh_tab_names()
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if M.is_transient(tabpage) then goto continue end
    local root = M.root(tabpage)
    if root then
      -- The tab root is authoritative.  Do not keep rendering a cached label
      -- after a worktree/tab transition has changed the workspace association.
      local label = label_for_root(root)
      if get_var(tabpage, label_var) ~= label then set_var(tabpage, label_var, label) end
      local name = label .. (tab_modified(tabpage, root) and " *" or "")
      if get_var(tabpage, "name") ~= name then set_var(tabpage, "name", name) end
    end
    ::continue::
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
  set_var(tabpage, role_var, "workspace")
  set_var(tabpage, label_var, label)
  set_var(tabpage, "name", label)
end

---@param root string
---@param opts? { workspace_for_path?: fun(path: string, current_root?: string): string, set_tab_dir?: function }
function M.initialize(root, opts)
  M.owner_root = normalize(root)
  registered_workspace_roots = {}
  workspace_for_path = opts and opts.workspace_for_path or workspace_for_path
  set_tab_dir = opts and opts.set_tab_dir or set_tab_dir
  local tabpage = vim.api.nvim_get_current_tabpage()
  set_var(tabpage, root_var, M.owner_root)
  set_var(tabpage, cwd_var, normalize(vim.fn.getcwd()))
  register_label(tabpage, M.owner_root)
  registered_workspace_roots[tabpage] = M.owner_root
  active_workspace_tab = tabpage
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
  registered_workspace_roots[tabpage] = root
end

---@param tabpage? integer
---@return string
function M.role(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return "invalid" end
  return get_var(tabpage, role_var) or "workspace"
end

---@param tabpage? integer
---@return boolean
function M.is_transient(tabpage) return M.role(tabpage) == "transient" end

---@param tabpage? integer
---@return integer|nil
function M.parent(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  local parent = tonumber(get_value_var(tabpage, parent_var))
  return parent and vim.api.nvim_tabpage_is_valid(parent) and parent or nil
end

---@param tabpage? integer
---@return string|nil
function M.kind(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  return vim.api.nvim_tabpage_is_valid(tabpage) and get_var(tabpage, kind_var) or nil
end

---@param parent? integer
---@return integer[]
function M.transient_children(parent)
  parent = parent or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(parent) then return {} end
  local children = {}
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    if M.is_transient(tabpage) and M.parent(tabpage) == parent then children[#children + 1] = tabpage end
  end
  return children
end

---@param parent integer
---@return boolean
---@return string|nil
function M.close_transient_children(parent)
  for _, child in ipairs(M.transient_children(parent)) do
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(child)) do
      if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
    if vim.api.nvim_tabpage_is_valid(child) then
      return false, ("could not close %s child view"):format(M.kind(child) or "transient")
    end
  end
  return true, nil
end

---@param tabpage integer
---@param parent integer
---@param kind string
function M.register_transient(tabpage, parent, kind)
  if not vim.api.nvim_tabpage_is_valid(tabpage) or not vim.api.nvim_tabpage_is_valid(parent) or tabpage == parent then
    return false
  end
  local root = M.root(parent)
  if not root then return false end
  local parent_number = vim.api.nvim_tabpage_get_number(parent)
  local ok, inherited_cwd = pcall(vim.fn.getcwd, -1, parent_number)
  local cwd = ok and inherited_cwd or M.cwd(parent) or root
  set_var(tabpage, role_var, "transient")
  set_var(tabpage, parent_var, parent)
  set_var(tabpage, kind_var, kind)
  set_var(tabpage, root_var, normalize(root))
  set_var(tabpage, cwd_var, normalize(cwd))
  workspace_active_focus[parent] = tabpage
  changed()
  return true
end

---@param workspace_tab integer
---@param focused_tab integer
function M.set_active_focus(workspace_tab, focused_tab)
  if vim.api.nvim_tabpage_is_valid(workspace_tab) and vim.api.nvim_tabpage_is_valid(focused_tab) then
    workspace_active_focus[workspace_tab] = focused_tab
  end
end

---@param kind string
---@param callback function
function M.with_transient(kind, callback)
  local previous = pending_transient
  pending_transient = {
    kind = kind,
    parent = M.effective_workspace_tab(),
  }
  local result = pack(xpcall(callback, debug.traceback))
  pending_transient = previous
  if not result[1] then error(result[2], 0) end
  return unpack(result, 2, result.n)
end

---@return integer[]
function M.workspace_tabpages()
  return vim.tbl_filter(
    function(tabpage) return vim.api.nvim_tabpage_is_valid(tabpage) and not M.is_transient(tabpage) end,
    vim.api.nvim_list_tabpages()
  )
end

---@param tabpage? integer
---@return integer|nil
function M.effective_workspace_tab(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  if not M.is_transient(tabpage) then return tabpage end
  local parent = M.parent(tabpage)
  if parent then return parent end
  local root = M.root(tabpage)
  for _, candidate in ipairs(M.workspace_tabpages()) do
    if M.root(candidate) == root then return candidate end
  end
  return nil
end

---@param workspace_tab? integer
---@return integer
function M.focused_tab(workspace_tab)
  workspace_tab = workspace_tab or M.effective_workspace_tab()
  if not workspace_tab or not vim.api.nvim_tabpage_is_valid(workspace_tab) then
    return vim.api.nvim_get_current_tabpage()
  end

  local last_active = workspace_active_focus[workspace_tab]
  if last_active and vim.api.nvim_tabpage_is_valid(last_active) then
    if last_active == workspace_tab or M.parent(last_active) == workspace_tab then
      return last_active
    end
  end

  local children = M.transient_children(workspace_tab)
  if #children > 0 then
    local ok, view_tabs = pcall(require, "plugins.diffview.tabs")
    local target_child = children[#children]
    if ok and type(view_tabs.last_used) == "function" then
      local best_used = -1
      for _, child in ipairs(children) do
        local used = view_tabs.last_used(child)
        if used > best_used then
          best_used = used
          target_child = child
        end
      end
    end
    if target_child and vim.api.nvim_tabpage_is_valid(target_child) then
      return target_child
    end
  end

  return workspace_tab
end

---@param delta integer
function M.cycle(delta)
  local tabpages = M.workspace_tabpages()
  if #tabpages == 0 then return end
  local current = M.effective_workspace_tab()
  local index = 1
  for candidate_index, tabpage in ipairs(tabpages) do
    if tabpage == current then
      index = candidate_index
      break
    end
  end
  index = ((index - 1 + delta) % #tabpages) + 1
  local target_workspace = tabpages[index]
  local target = M.focused_tab(target_workspace)
  vim.api.nvim_set_current_tabpage(target)
end

local function track_active_tab()
  local current = vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(current) then return end

  local parent = M.effective_workspace_tab(current)
  if parent and vim.api.nvim_tabpage_is_valid(parent) then
    workspace_active_focus[parent] = current
  end

  if not M.is_transient(current) then
    if active_workspace_tab and active_workspace_tab ~= current and vim.api.nvim_tabpage_is_valid(active_workspace_tab) then
      previous_workspace_tab = active_workspace_tab
    end
    active_workspace_tab = current
  end
end

---Toggle between the current workspace tab and its active transient child (Diffview),
---or toggle between the current workspace tab and the previously active workspace tab.
function M.toggle_alternate()
  local current = vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(current) then return end

  if M.is_transient(current) then
    local parent = M.parent(current) or M.effective_workspace_tab(current)
    if parent and vim.api.nvim_tabpage_is_valid(parent) then
      vim.api.nvim_set_current_tabpage(parent)
      return
    end
  else
    local children = M.transient_children(current)
    if #children > 0 then
      local ok, view_tabs = pcall(require, "plugins.diffview.tabs")
      local target_child = children[#children]
      if ok and type(view_tabs.last_used) == "function" then
        local best_used = -1
        for _, child in ipairs(children) do
          local used = view_tabs.last_used(child)
          if used > best_used then
            best_used = used
            target_child = child
          end
        end
      end
      if target_child and vim.api.nvim_tabpage_is_valid(target_child) then
        vim.api.nvim_set_current_tabpage(target_child)
        return
      end
    end

    if
      previous_workspace_tab
      and previous_workspace_tab ~= current
      and vim.api.nvim_tabpage_is_valid(previous_workspace_tab)
      and not M.is_transient(previous_workspace_tab)
    then
      local target = M.focused_tab(previous_workspace_tab)
      vim.api.nvim_set_current_tabpage(target)
      return
    end

    local tabpages = M.workspace_tabpages()
    if #tabpages > 1 then
      for _, tabpage in ipairs(tabpages) do
        if tabpage ~= current then
          local target = M.focused_tab(tabpage)
          vim.api.nvim_set_current_tabpage(target)
          return
        end
      end
    end
  end
end

---@param tabpage? integer
---@return string|nil
function M.label(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tabpage) then return nil end
  local root = M.root(tabpage)
  return root and label_for_root(root) or get_var(tabpage, label_var)
end

---@param root string
---@return integer|nil
function M.find(root)
  root = normalize(root)
  for _, tabpage in ipairs(M.workspace_tabpages()) do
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
  for _, tabpage in ipairs(M.workspace_tabpages()) do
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
function M.session_is_mixed() return M.has_auxiliary_tabs() or M.has_auxiliary_buffers() end

changed = function()
  vim.schedule(function()
    refresh_tab_names()
    pcall(vim.cmd, "redrawtabline")
    local ok, lualine = pcall(require, "lualine")
    if ok then pcall(lualine.refresh) end
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "WorkspaceTabChanged" })
  end)
end

local function cleanup_orphan_buffers()
  local pins = require("plugins.bufferline.pins")
  local modified = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted then
      local root = M.buffer_root(bufnr)
      local visible = #(vim.fn.win_findbuf(bufnr) or {}) > 0
      -- A closed primary tab becomes dormant just like a linked-worktree tab.
      -- Keep owner_root as the process identity, but release clean buffers when
      -- no native workspace tab still represents that root.
      if root and not M.find(root) and not visible then
        if vim.bo[bufnr].modified then
          modified = modified + 1
        else
          pins.delete(bufnr, { force = false })
        end
      end
    end
  end
  if modified > 0 then
    require("core.notify").notify(
      "workspace_buffers_kept",
      ("%d modified workspace buffer%s kept; related LSP clients remain attached"):format(
        modified,
        modified == 1 and " was" or "s were"
      ),
      { title = "Workspace Tabs" }
    )
  end
end

local function cleanup_closed_workspace_lsps()
  local closed_roots = {}
  for tabpage, root in pairs(registered_workspace_roots) do
    if not vim.api.nvim_tabpage_is_valid(tabpage) then
      registered_workspace_roots[tabpage] = nil
      closed_roots[root] = true
    end
  end

  local lifecycle = require("core.workspace_lsp")
  for root in pairs(closed_roots) do
    lifecycle.stop_orphaned(root, {
      root_active = function(candidate) return M.find(candidate) ~= nil end,
    })
  end
end

local function open_workspace_dashboard(placeholder, win)
  -- Bufferline is normally file-lazy. Worktree tabs can be opened directly
  -- from the dashboard, so load it here and restore the shared tabline.
  pcall(require, "plugins.bufferline")
  vim.o.showtabline = 2
  local snacks_ok, snacks = pcall(require, "snacks")
  if snacks_ok and snacks.dashboard and type(snacks.dashboard.open) == "function" then
    -- A manual dashboard defaults to a floating window with a backdrop.
    -- Reuse this tab's normal placeholder window instead so opening a file
    -- cannot leave the placeholder exposed as a one-line split underneath.
    snacks.dashboard.open({ buf = placeholder, win = win })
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
  local saved, save_error = require("core.workspace_session").save({ quiet = true })
  if not saved then return false, tostring(save_error), nil end
  local created
  local placeholder
  local ok, err = xpcall(function()
    -- Open with the source buffer first, then replace it with an explicit
    -- normal, listed placeholder. This preserves :tabnew's event order:
    -- tab/window enter, buffer creation, then the buffer switch.
    created = vim.api.nvim_open_tabpage(0, true, {})
    placeholder = vim.api.nvim_create_buf(true, false)
    if placeholder == 0 then error("failed to create workspace placeholder buffer") end
    vim.api.nvim_win_set_buf(0, placeholder)
    -- nvim_open_tabpage() emits the individual enter events in 0.12, but not
    -- the composite TabNewEntered event that :tabnew emits after BufEnter.
    vim.api.nvim_exec_autocmds("TabNewEntered", { modeline = false })
    M.register(created, root, cwd)
    vim.b[placeholder].workspace_security_root = root
    vim.b[placeholder].workspace_tab_placeholder = true
    if not set_tab_dir then error("workspace tab security is not initialized") end
    local changed_cwd, cwd_error = set_tab_dir(cwd, root)
    if not changed_cwd then error(cwd_error) end
    if not opts or opts.dashboard ~= false then
      open_workspace_dashboard(placeholder, vim.api.nvim_get_current_win())
    end
  end, debug.traceback)
  if not ok then
    if created and vim.api.nvim_tabpage_is_valid(created) then
      pcall(vim.api.nvim_set_current_tabpage, created)
      pcall(vim.cmd, "tabclose!")
    end
    if vim.api.nvim_tabpage_is_valid(source) then pcall(vim.api.nvim_set_current_tabpage, source) end
    if placeholder and vim.api.nvim_buf_is_valid(placeholder) and #vim.fn.win_findbuf(placeholder) == 0 then
      pcall(vim.api.nvim_buf_delete, placeholder, { force = true })
    end
    return false, tostring(err), nil
  end
  changed()
  return true, nil, created
end

---Attach a trusted worktree to the current workspace tab without restarting.
---@param root string
---@param cwd string
---@param opts? { dashboard?: boolean }
---@return boolean
---@return string|nil
---@return integer|nil
function M.attach(root, cwd, opts)
  root, cwd = normalize(root), normalize(cwd)
  if vim.fn.isdirectory(root) ~= 1 or vim.fn.isdirectory(cwd) ~= 1 then
    return false, "target worktree directory does not exist", nil
  end
  if not set_tab_dir then return false, "workspace tab security is not initialized", nil end

  local current = vim.api.nvim_get_current_tabpage()
  if M.is_transient(current) then return false, "cannot attach a worktree from a transient plugin view", nil end

  local existing = M.find(root)
  if existing and existing ~= current then
    vim.api.nvim_set_current_tabpage(existing)
    local ok, err = set_tab_dir(cwd, root)
    if not ok then return false, err, nil end
    changed()
    return true, nil, existing
  end

  if existing == current then
    local ok, err = set_tab_dir(cwd, root)
    if not ok then return false, err, nil end
    changed()
    return true, nil, current
  end

  local safe, safety_error = require("core.workspace_tab_close").guard(M, current, { quiet = true })
  if not safe then return false, safety_error, nil end

  -- Save the source root before changing the tab's workspace identity. This
  -- is the same persistence boundary used when opening a separate tab.
  local saved, save_error = require("core.workspace_session").save({ quiet = true })
  if not saved then return false, tostring(save_error), nil end

  local children_closed, child_error = M.close_transient_children(current)
  if not children_closed then return false, child_error, nil end

  local normal_windows = vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
    vim.api.nvim_tabpage_list_wins(current)
  )
  local anchor = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(anchor).relative ~= "" then anchor = normal_windows[1] end
  if not anchor then return false, "the current tab has no normal window", nil end

  local old_root = M.root(current)
  local old_cwd = M.cwd(current) or vim.fn.getcwd()
  local old_buf = vim.api.nvim_win_get_buf(anchor)
  local placeholder = vim.api.nvim_create_buf(true, false)
  vim.b[placeholder].workspace_security_root = root
  vim.b[placeholder].workspace_tab_placeholder = true

  local ok, err = xpcall(function()
    -- Replace the visible source buffer before registering the target root so
    -- BufEnter cannot classify the placeholder as belonging to the old root.
    vim.api.nvim_set_current_win(anchor)
    vim.api.nvim_win_set_buf(anchor, placeholder)

    local changed_cwd, cwd_error = set_tab_dir(cwd, root)
    if not changed_cwd then error(cwd_error) end

    for _, win in ipairs(normal_windows) do
      if win ~= anchor and vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
    end
    if not opts or opts.dashboard ~= false then open_workspace_dashboard(placeholder, anchor) end
  end, debug.traceback)

  if not ok then
    if vim.api.nvim_win_is_valid(anchor) then
      pcall(vim.api.nvim_set_current_win, anchor)
      pcall(vim.api.nvim_win_set_buf, anchor, old_buf)
    end
    pcall(set_tab_dir, old_cwd, old_root)
    if vim.api.nvim_buf_is_valid(placeholder) then pcall(vim.api.nvim_buf_delete, placeholder, { force = true }) end
    return false, tostring(err), nil
  end

  cleanup_orphan_buffers()
  if old_root and old_root ~= root then
    pcall(require("core.workspace_lsp").stop_orphaned, old_root, {
      root_active = function(candidate) return M.find(candidate) ~= nil end,
    })
  end
  changed()
  return true, nil, current
end

---@param opts? { security?: table }
function M.setup(opts)
  require("core.workspace_session").setup({
    tabs = M,
    security = opts and opts.security,
    close = require("core.workspace_tab_close"),
  })
  local group = vim.api.nvim_create_augroup("WorkspaceTabs", { clear = true })
  vim.api.nvim_create_autocmd("TabNewEntered", {
    group = group,
    callback = function()
      if not pending_transient or not pending_transient.parent then return end
      M.register_transient(vim.api.nvim_get_current_tabpage(), pending_transient.parent, pending_transient.kind)
    end,
    desc = "Attach transient tabs to their source workspace",
  })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(args)
      local root = M.root()
      claim_blank_buffer(args.buf, root)
      if
        vim.b[args.buf].workspace_tab_placeholder == true
        or not vim.bo[args.buf].buflisted
        or vim.bo[args.buf].buftype ~= ""
        or M.buffer_root(args.buf) ~= root
      then
        return
      end
      vim.schedule(function()
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          if
            vim.api.nvim_buf_is_valid(bufnr)
            and vim.b[bufnr].workspace_tab_placeholder == true
            and M.buffer_root(bufnr) == root
            and #(vim.fn.win_findbuf(bufnr) or {}) == 0
          then
            require("plugins.bufferline.pins").delete(bufnr, { force = true })
          end
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = function()
      track_active_tab()
      changed()
    end,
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
        if previous_workspace_tab and not vim.api.nvim_tabpage_is_valid(previous_workspace_tab) then
          previous_workspace_tab = nil
        end
        if active_workspace_tab and not vim.api.nvim_tabpage_is_valid(active_workspace_tab) then
          active_workspace_tab = nil
        end
        track_active_tab()
        cleanup_orphan_buffers()
        cleanup_closed_workspace_lsps()
        changed()
      end)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function() require("core.workspace_lsp").stop_all() end,
    desc = "Stop all LSP clients before Neovim exits",
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function() require("core.workspace_tab_close").on_cmdline_leave(M) end,
    desc = "Save workspace layout and guard auxiliary tab closure",
  })
end

return M
