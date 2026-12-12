-- Declarative sessions scoped to one canonical workspace root and one tab.

local M = {}

local state_version = 3
local max_state_bytes = 1024 * 1024
local max_buffers = 1024
local max_windows = 64
local max_depth = 32
local configured_directory
local workspace_tabs
local workspace_security
local workspace_close

local paths = require("core.workspace_path")
local normalize = paths.canonical

local function path_key(path, is_windows)
  if is_windows then return path:gsub("\\", "/"):lower() end
  return path
end

local function paths_equal(left, right, is_windows)
  if type(left) ~= "string" or type(right) ~= "string" then return false end
  return path_key(left, is_windows) == path_key(right, is_windows)
end

local function normalized_path_within(path, root, is_windows)
  path, root = path_key(path, is_windows), path_key(root, is_windows)
  if path == root then return true end
  local suffix = root:sub(-1) == "/" and "" or "/"
  return vim.startswith(path, root .. suffix)
end

local function path_within(path, root)
  path, root = normalize(path), normalize(root)
  return normalized_path_within(path, root, vim.fn.has("win32") == 1)
end

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Workspace Session" }) end

local function state_directory(opts)
  return opts and opts.directory
    or configured_directory
    or paths.join(vim.fn.stdpath("state"), "workspace-sessions")
end

local function state_path(root, opts)
  return paths.join(state_directory(opts), vim.fn.sha256(normalize(root)) .. ".json")
end

local function relative_path(root, path)
  local relative = vim.fs.relpath(root, path)
  if
    type(relative) ~= "string"
    or relative == ""
    or relative == "."
    or relative == ".."
    or relative:match("^%.%.[/\\]")
  then
    return nil
  end
  return relative
end

local function eligible_buffer(bufnr, root)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then return nil end
  -- Git opens COMMIT_EDITMSG in a normal file buffer, but it is editor-owned
  -- metadata rather than a workspace document worth restoring on restart.
  if vim.b[bufnr].workspace_security_git_editor_artifact == true then return nil end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then return nil end
  local canonical = vim.uv.fs_realpath(vim.fs.normalize(vim.fn.fnamemodify(name, ":p")))
  local stat = canonical and vim.uv.fs_stat(canonical) or nil
  if not canonical or not stat or stat.type ~= "file" or not path_within(canonical, root) then return nil end
  local relative = relative_path(root, canonical)
  if relative == ".git/COMMIT_EDITMSG" then return nil end
  return relative
end

local function eligible_window(win, root)
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_config(win).relative ~= "" then return nil end
  local relative = eligible_buffer(vim.api.nvim_win_get_buf(win), root)
  if not relative then return nil end
  local ok, view = pcall(vim.api.nvim_win_call, win, vim.fn.winsaveview)
  if not ok or type(view) ~= "table" then return nil end
  return {
    kind = "leaf",
    path = relative,
    view = {
      lnum = tonumber(view.lnum) or 1,
      col = tonumber(view.col) or 0,
      topline = tonumber(view.topline) or 1,
      leftcol = tonumber(view.leftcol) or 0,
      skipcol = tonumber(view.skipcol) or 0,
      curswant = tonumber(view.curswant) or 0,
    },
    active = win == vim.api.nvim_get_current_win(),
  }
end

local function serialize_buffers(root)
  local buffers = {}
  local pinned = {}
  local seen = {}
  local pins = require("plugins.bufferline.pins")
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted and workspace_tabs.buffer_root(bufnr) == root then
      local relative = eligible_buffer(bufnr, root)
      if relative and not seen[relative] then
        seen[relative] = true
        buffers[#buffers + 1] = relative
        if pins.is_pinned(bufnr) then pinned[#pinned + 1] = relative end
        if #buffers > max_buffers then return nil, "workspace has too many listed buffers to save" end
      end
    end
  end
  return buffers, pinned
end

local function serialize_layout(layout, leaves)
  if type(layout) ~= "table" then return nil end
  if layout[1] == "leaf" then return leaves[layout[2]] end
  if layout[1] ~= "row" and layout[1] ~= "col" or type(layout[2]) ~= "table" then return nil end
  local children = {}
  for _, child in ipairs(layout[2]) do
    local serialized = serialize_layout(child, leaves)
    if serialized then children[#children + 1] = serialized end
  end
  if #children == 0 then return nil end
  if #children == 1 then return children[1] end
  return { kind = layout[1], children = children }
end

local function current_context()
  local tabs = workspace_tabs
  if not tabs or not workspace_security then return nil, nil, "workspace sessions are not initialized" end
  local tabpage = vim.api.nvim_get_current_tabpage()
  if tabs.is_transient(tabpage) then
    return nil, nil, "workspace sessions are unavailable inside transient plugin views"
  end
  local root = tabs.root(tabpage)
  if not root then return nil, nil, "the current tab has no workspace root" end
  root = normalize(root)
  if not workspace_security.is_trusted(root) then return nil, nil, "the current workspace is not trusted" end
  return root, tabpage, nil
end

local function write_state(path, state)
  local directory = vim.fs.dirname(path)
  if vim.fn.mkdir(directory, "p") == 0 and vim.fn.isdirectory(directory) ~= 1 then
    return false, "could not create the session directory"
  end
  pcall(vim.uv.fs_chmod, directory, 448) -- 0700
  local encoded_ok, encoded = pcall(vim.json.encode, state)
  if not encoded_ok then return false, "could not encode the workspace layout" end
  local temporary = ("%s.tmp.%d.%d"):format(path, vim.fn.getpid(), vim.uv.hrtime())
  local wrote, result = pcall(vim.fn.writefile, { encoded }, temporary, "b")
  if not wrote or result ~= 0 then
    pcall(vim.fn.delete, temporary)
    return false, "could not write the workspace session"
  end
  pcall(vim.uv.fs_chmod, temporary, 384) -- 0600
  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then
    pcall(vim.fn.delete, temporary)
    return false, tostring(rename_error or "could not replace the workspace session")
  end
  return true, nil
end

---@param opts? { directory?: string, quiet?: boolean }
---@return boolean
---@return string|nil
function M.save(opts)
  local root, tabpage, context_error = current_context()
  if not root then
    if context_error == "the current workspace is not trusted" and opts and opts.quiet then return true, "untrusted" end
    if not (opts and opts.quiet) then notify("worktree_tab_session_save_failed", context_error) end
    return false, context_error
  end

  local leaves = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    local leaf = eligible_window(win, root)
    if leaf then leaves[win] = leaf end
  end
  local layout = serialize_layout(vim.fn.winlayout(), leaves)
  -- A dashboard-only or empty tab must not erase its last useful snapshot.
  if not layout then return true, "empty" end
  local buffers, pinned_or_error = serialize_buffers(root)
  if not buffers then
    if not (opts and opts.quiet) then notify("worktree_tab_session_save_failed", pinned_or_error) end
    return false, pinned_or_error
  end

  local cwd = normalize(vim.fn.getcwd(-1, vim.api.nvim_tabpage_get_number(tabpage)))
  local relative_cwd = path_within(cwd, root) and (vim.fs.relpath(root, cwd) or ".") or "."
  local ok, err = write_state(state_path(root, opts), {
    version = state_version,
    root = root,
    cwd = relative_cwd,
    saved_at = os.time(),
    buffers = buffers,
    pinned = pinned_or_error,
    layout = layout,
  })
  if not ok then
    if not (opts and opts.quiet) then notify("worktree_tab_session_save_failed", err) end
    return false, err
  end
  if not (opts and opts.quiet) then notify("worktree_tab_session_saved", vim.fn.fnamemodify(root, ":~")) end
  return true, nil
end

---@param opts? { directory?: string, quiet?: boolean }
---@return boolean
---@return string|nil
function M.save_all(opts)
  if not workspace_tabs or not workspace_security or not workspace_security.is_trusted() then return true, nil end
  local original_tab = vim.api.nvim_get_current_tabpage()
  local original_win = vim.api.nvim_get_current_win()
  local errors = {}
  for _, tabpage in ipairs(workspace_tabs.workspace_tabpages()) do
    if vim.api.nvim_tabpage_is_valid(tabpage) then
      vim.api.nvim_set_current_tabpage(tabpage)
      local saved, detail = M.save({ directory = opts and opts.directory, quiet = true })
      if not saved then errors[#errors + 1] = detail or "unknown save error" end
    end
  end
  if vim.api.nvim_tabpage_is_valid(original_tab) then
    vim.api.nvim_set_current_tabpage(original_tab)
    if vim.api.nvim_win_is_valid(original_win) then vim.api.nvim_set_current_win(original_win) end
  end
  if #errors > 0 then
    local detail = table.concat(errors, "\n")
    if not (opts and opts.quiet) then notify("worktree_tab_session_save_failed", detail) end
    return false, detail
  end
  return true, nil
end

local function read_state(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil, "missing" end
  if stat.type ~= "file" or (tonumber(stat.size) or max_state_bytes + 1) > max_state_bytes then
    return nil, "invalid session file"
  end
  local file = io.open(path, "rb")
  if not file then return nil, "could not read the workspace session" end
  local contents = file:read("*a")
  file:close()
  local ok, decoded = pcall(vim.json.decode, contents)
  if not ok or type(decoded) ~= "table" then return nil, "invalid session JSON" end
  return decoded, nil
end

local function safe_relative(value, is_windows)
  if is_windows == nil then is_windows = vim.fn.has("win32") == 1 end
  return type(value) == "string"
    and value ~= ""
    and value:sub(1, 1) ~= "/"
    and value:sub(1, 1) ~= "\\"
    and not value:match("^%a:")
    and not value:match("^[/\\][/\\]")
    and value ~= ".."
    and not value:match("^%.%.[/\\]")
    and not value:match("[/\\]%.%.[/\\]")
    and not value:match("[/\\]%.%.$")
    and not value:find("\0", 1, true)
    and (not is_windows or not value:find(":", 1, true))
end

---@return string|nil path
---@return "missing"|"unsafe"|nil status
local function resolve_file(root, relative)
  if not safe_relative(relative) then return nil, "unsafe" end
  local candidate = paths.join(root, relative)
  local stat = vim.uv.fs_stat(candidate)
  if not stat or stat.type ~= "file" then return nil, "missing" end
  local path = vim.uv.fs_realpath(candidate)
  if not path or not path_within(path, root) then return nil, "unsafe" end
  -- A directory may have become a separate checkout since the snapshot.
  -- Skip those files before bufload can launch an isolated editor.
  if workspace_security.workspace_for_path(path, root) ~= root then return nil, "missing" end
  return path, nil
end

local function validate_view(view)
  if type(view) ~= "table" then return nil end
  local clean = {}
  for _, key in ipairs({ "lnum", "col", "topline", "leftcol", "skipcol", "curswant" }) do
    local value = tonumber(view[key])
    if not value or value < 0 or value > 2147483647 then return nil end
    clean[key] = math.floor(value)
  end
  clean.lnum = math.max(clean.lnum, 1)
  clean.topline = math.max(clean.topline, 1)
  return clean
end

local function validate_layout(node, root, depth, counter, missing)
  if type(node) ~= "table" or depth > max_depth then return nil, "invalid session layout" end
  if node.kind == "leaf" then
    counter.count = counter.count + 1
    if counter.count > max_windows then return nil, "workspace session has too many windows" end
    local view = validate_view(node.view)
    if not view then return nil, "workspace session contains an unsafe file or view" end
    local path, path_status = resolve_file(root, node.path)
    if path_status == "unsafe" then return nil, "workspace session contains an unsafe file or view" end
    if path_status == "missing" then
      missing[node.path] = true
      return nil, nil
    end
    return {
      kind = "leaf",
      path = path,
      view = view,
      active = node.active == true,
    }, nil
  end
  if node.kind ~= "row" and node.kind ~= "col" or type(node.children) ~= "table" or #node.children < 2 then
    return nil, "invalid session layout"
  end
  local clean = { kind = node.kind, children = {} }
  for _, child in ipairs(node.children) do
    local validated, err = validate_layout(child, root, depth + 1, counter, missing)
    if err then return nil, err end
    if validated then clean.children[#clean.children + 1] = validated end
  end
  if #clean.children == 0 then return nil, nil end
  if #clean.children == 1 then return clean.children[1], nil end
  return clean, nil
end

local function validate_buffers(buffers, root, missing)
  if buffers == nil then return {} end
  if type(buffers) ~= "table" or not vim.islist(buffers) or #buffers > max_buffers then
    return nil, "workspace session has an invalid buffer list"
  end
  local validated = {}
  local seen = {}
  for _, relative in ipairs(buffers) do
    local path, path_status = resolve_file(root, relative)
    if path_status == "unsafe" then return nil, "workspace session contains an unsafe buffer path" end
    if path_status == "missing" then
      missing[relative] = true
    elseif not seen[path] then
      seen[path] = true
      validated[#validated + 1] = path
    end
  end
  return validated, nil
end

local function validate_state(state, root)
  local is_windows = vim.fn.has("win32") == 1
  local missing = {}
  if
    (state.version ~= 1 and state.version ~= 2 and state.version ~= state_version)
    or not paths_equal(state.root, root, is_windows)
  then
    return nil, "workspace session belongs to a different root"
  end
  local cwd_relative = state.cwd == "." and "." or state.cwd
  if not safe_relative(cwd_relative) and cwd_relative ~= "." then return nil, "workspace session has an unsafe cwd" end
  local cwd_candidate = paths.join(root, cwd_relative)
  local cwd_stat = vim.uv.fs_stat(cwd_candidate)
  local cwd_fallback = not cwd_stat or cwd_stat.type ~= "directory"
  local cwd = cwd_fallback and root or vim.uv.fs_realpath(cwd_candidate)
  if not cwd_fallback and (not cwd or not path_within(cwd, root)) then
    return nil, "workspace session contains an unsafe cwd"
  end
  if not cwd_fallback and workspace_security.workspace_for_path(cwd, root) ~= root then
    cwd, cwd_fallback = root, true
  end
  local layout, layout_error = validate_layout(state.layout, root, 1, { count = 0 }, missing)
  if layout_error then return nil, layout_error end
  local buffers, buffer_error = validate_buffers(state.version == 1 and nil or state.buffers, root, missing)
  if not buffers then return nil, buffer_error end
  local pinned
  if state.version == state_version then
    if state.pinned == nil then return nil, "workspace session has no pinned buffer list" end
    local pin_error
    pinned, pin_error = validate_buffers(state.pinned, root, missing)
    if not pinned then return nil, pin_error end
    local saved = {}
    for _, path in ipairs(buffers) do
      saved[path] = true
    end
    for _, path in ipairs(pinned) do
      if not saved[path] then return nil, "workspace session pins a buffer outside its buffer list" end
    end
  end
  if not layout and #buffers > 0 then
    local fallback_path = (pinned and #pinned > 0 and pinned[1]) or buffers[1]
    layout = {
      kind = "leaf",
      path = fallback_path,
      view = {
        lnum = 1,
        col = 0,
        topline = 1,
        leftcol = 0,
        skipcol = 0,
        curswant = 0,
      },
      active = true,
    }
  end
  local missing_paths = {}
  for relative in pairs(missing) do
    missing_paths[#missing_paths + 1] = relative
  end
  table.sort(missing_paths)
  return {
    cwd = cwd,
    cwd_fallback = cwd_fallback,
    buffers = buffers,
    pinned = pinned,
    layout = layout,
    missing = missing_paths,
  },
    nil
end

local function prepare_buffer(path, root, load)
  local bufnr = vim.fn.bufadd(path)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil, "could not add " .. path end
  local was_listed = vim.bo[bufnr].buflisted
  local previous_root = vim.b[bufnr].workspace_security_root
  -- Stamp ownership before BufRead/FileType so Bufferline and workspace-aware
  -- tooling classify a restored hidden buffer under the correct tab root.
  vim.bo[bufnr].buflisted = true
  vim.b[bufnr].workspace_security_root = root
  if load then
    local loaded = pcall(vim.fn.bufload, bufnr)
    if not loaded or not vim.api.nvim_buf_is_loaded(bufnr) then
      vim.bo[bufnr].buflisted = was_listed
      vim.b[bufnr].workspace_security_root = previous_root
      return nil, "could not load " .. path
    end
  end
  return bufnr, nil
end

local function prepare_layout_buffers(node, root)
  if node.kind == "leaf" then
    local bufnr, err = prepare_buffer(node.path, root, true)
    if not bufnr then return false, err end
    node.bufnr = bufnr
    return true, nil
  end
  for _, child in ipairs(node.children) do
    local ok, err = prepare_layout_buffers(child, root)
    if not ok then return false, err end
  end
  return true, nil
end

local function prepare_hidden_buffers(buffers, root)
  for _, path in ipairs(buffers) do
    -- Bufferline tracks loaded buffers. Restore hidden files as loaded/listed
    -- so they return to the workspace buffer list without changing windows.
    local bufnr, err = prepare_buffer(path, root, true)
    if not bufnr then return false, err end
  end
  return true, nil
end

local function first_leaf(node)
  while node.kind ~= "leaf" do
    node = node.children[1]
  end
  return node
end

local function build_layout(node, anchor, restored)
  if node.kind == "leaf" then
    vim.api.nvim_win_set_buf(anchor, node.bufnr)
    restored[#restored + 1] = { win = anchor, node = node }
    return
  end
  local anchors = { anchor }
  local direction = node.kind == "row" and "right" or "below"
  for index = 2, #node.children do
    local leaf = first_leaf(node.children[index])
    anchors[index] = vim.api.nvim_open_win(leaf.bufnr, false, { split = direction, win = anchors[index - 1] })
  end
  for index, child in ipairs(node.children) do
    build_layout(child, anchors[index], restored)
  end
end

local function restore_views(restored)
  local active
  -- Absolute window dimensions from another UI can consume rows reserved for
  -- a global statusline/cmdline. Let Neovim size the restored topology against
  -- the current UI so lualine stays anchored at the bottom.
  pcall(vim.cmd, "wincmd =")
  for _, item in ipairs(restored) do
    pcall(vim.api.nvim_win_call, item.win, function() vim.fn.winrestview(item.node.view) end)
    if item.node.active then active = item.win end
  end
  vim.api.nvim_set_current_win(active or restored[1].win)
end

local function partial_restore_detail(validated, stale)
  local lines = {}
  if stale then
    lines[#lines + 1] = "No saved files available in this workspace. Kept the current layout"
  elseif #validated.missing > 0 then
    lines[#lines + 1] = ("Skipped %d saved file%s no longer in this workspace"):format(
      #validated.missing,
      #validated.missing == 1 and "" or "s"
    )
    local shown = math.min(#validated.missing, 5)
    for index = 1, shown do
      lines[#lines + 1] = "- " .. validated.missing[index]
    end
    if #validated.missing > shown then lines[#lines + 1] = ("- and %d more"):format(#validated.missing - shown) end
  end
  if validated.cwd_fallback and not stale then
    lines[#lines + 1] = "Saved working directory unavailable in this workspace. Used the workspace root"
  end
  return table.concat(lines, "\n")
end

---@param opts? { directory?: string, quiet?: boolean }
---@return boolean
---@return string|nil
function M.restore(opts)
  local root, tabpage, context_error = current_context()
  if not root then
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", context_error) end
    return false, context_error
  end
  local state, read_error = read_state(state_path(root, opts))
  if not state then
    if read_error == "missing" then
      if not (opts and opts.quiet) then notify("worktree_tab_session_none", vim.fn.fnamemodify(root, ":~")) end
    elseif not (opts and opts.quiet) then
      notify("worktree_tab_session_restore_failed", read_error)
    end
    return false, read_error
  end
  local validated, validation_error = validate_state(state, root)
  if not validated then
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", validation_error) end
    return false, validation_error
  end
  local partial = #validated.missing > 0 or validated.cwd_fallback
  if not validated.layout and #validated.buffers == 0 then
    if not (opts and opts.quiet) then
      notify("worktree_tab_session_restored_partial", partial_restore_detail(validated, true))
    end
    return true, "stale"
  end
  local safe, safety_error = workspace_close.guard(workspace_tabs, tabpage, { quiet = true })
  if not safe then
    local detail = safety_error or "the workspace has active state"
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_blocked", detail) end
    return false, detail
  end
  local hidden_prepared, hidden_error = prepare_hidden_buffers(validated.buffers, root)
  if not hidden_prepared then
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", hidden_error) end
    return false, hidden_error
  end
  if validated.layout then
    local prepared, prepare_error = prepare_layout_buffers(validated.layout, root)
    if not prepared then
      if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", prepare_error) end
      return false, prepare_error
    end
  end
  if validated.pinned then
    local pins_applied, pin_error = require("plugins.bufferline.pins").apply(validated.buffers, validated.pinned)
    if not pins_applied then
      if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", pin_error) end
      return false, pin_error
    end
  end
  local changed_cwd, cwd_error = workspace_security.set_tab_dir(validated.cwd, root)
  if not changed_cwd then
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", cwd_error) end
    return false, cwd_error
  end

  if not validated.layout then
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "WorkspaceTabChanged" })
    if not (opts and opts.quiet) then
      notify("worktree_tab_session_restored_partial", partial_restore_detail(validated, false))
    end
    return true, "partial"
  end

  local normal_windows = vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
    vim.api.nvim_tabpage_list_wins(tabpage)
  )
  local anchor = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(anchor).relative ~= "" then anchor = normal_windows[1] end
  if not anchor then return false, "the current tab has no normal window" end
  for _, win in ipairs(normal_windows) do
    if win ~= anchor then vim.api.nvim_win_close(win, true) end
  end
  vim.api.nvim_set_current_win(anchor)
  local restored = {}
  local built, build_error = xpcall(function() build_layout(validated.layout, anchor, restored) end, debug.traceback)
  if not built then
    if not (opts and opts.quiet) then notify("worktree_tab_session_restore_failed", build_error) end
    return false, build_error
  end
  restore_views(restored)
  pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "WorkspaceTabChanged" })
  if not (opts and opts.quiet) then
    if partial then
      notify("worktree_tab_session_restored_partial", partial_restore_detail(validated, false))
    else
      notify("worktree_tab_session_restored", vim.fn.fnamemodify(root, ":~"))
    end
  end
  return true, partial and "partial" or nil
end

---@param opts? { directory?: string, tabs?: table, security?: table, close?: table }
function M.setup(opts)
  configured_directory = opts and opts.directory
    or configured_directory
    or (type(vim.g.workspace_session_test_directory) == "string" and vim.g.workspace_session_test_directory or nil)
  workspace_tabs = opts and opts.tabs or workspace_tabs
  workspace_security = opts and opts.security or workspace_security
  workspace_close = opts and opts.close or workspace_close
  vim.api.nvim_create_user_command("WorkspaceSessionSave", function() M.save() end, {
    desc = "Save the current workspace layout",
    force = true,
  })
  vim.api.nvim_create_user_command("WorkspaceSessionRestore", function() M.restore() end, {
    desc = "Restore the current workspace layout into this tab",
    force = true,
  })
  vim.keymap.set("n", "<leader>sr", M.restore, { desc = "Restore Workspace Session" })

  local group = vim.api.nvim_create_augroup("WorkspaceSession", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      local saved, err = M.save_all({ quiet = true })
      if not saved then notify("worktree_tab_session_save_failed", err) end
    end,
    desc = "Save every trusted workspace tab before exit",
  })
end

M._state_path = state_path
M._test = {
  normalized_path_within = normalized_path_within,
  paths_equal = paths_equal,
  safe_relative = safe_relative,
}

return M
