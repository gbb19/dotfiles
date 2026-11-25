local M = {}

local MAX_FILE_LINES = 40000
local UPDATE_DELAY_MS = 80
local sessions = setmetatable({}, { __mode = "k" })
local next_session_id = 0
local previews = {}

local function canonical_path(path)
  path = vim.fs.normalize(path)
  local realpath = vim.uv.fs_realpath(path)
  if realpath then return vim.fs.normalize(realpath) end
  local parent = vim.fs.dirname(path)
  local real_parent = parent and vim.uv.fs_realpath(parent) or nil
  return real_parent and vim.fs.joinpath(real_parent, vim.fs.basename(path)) or path
end

local function normalize_root(root)
  root = canonical_path(root)
  if root ~= "/" then root = root:gsub("/+$", "") end
  return root
end

local function buffer_path(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then return end
  local preview = previews[bufnr]
  if preview then return preview.valid() and preview.path or nil end
  if vim.bo[bufnr].buftype ~= "" then return end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then return end
  return canonical_path(name)
end

local function relative_path(session, bufnr)
  local path = buffer_path(bufnr)
  if not path then return end
  local prefix = session.root == "/" and "/" or (session.root .. "/")
  if path:sub(1, #prefix) ~= prefix then return end
  return path:sub(#prefix + 1), path
end

local function split_lines(text)
  if text == "" then return {} end
  text = text:gsub("\r\n", "\n")
  if text:sub(-1) == "\n" then text = text:sub(1, -2) end
  return vim.split(text, "\n", { plain = true })
end

local function run_git(session, args, callback, stdin)
  local command = { "git", "-c", "core.quotepath=false", "--no-pager" }
  vim.list_extend(command, args)
  local ok, process =
    pcall(vim.system, command, { cwd = session.root, text = true, stdin = stdin }, vim.schedule_wrap(callback))
  if ok then return process end
  vim.schedule(function() callback({ code = -1, stdout = "", stderr = tostring(process) }) end)
end

local function parse_rename_map(output)
  local tokens = {}
  for token in output:gmatch("([^%z]+)%z") do
    tokens[#tokens + 1] = token
  end

  local result = {}
  local index = 1
  while index <= #tokens do
    local status = tokens[index]
    index = index + 1
    if status:match("^[RC]") then
      local oldpath, newpath = tokens[index], tokens[index + 1]
      if oldpath and newpath then result[newpath] = oldpath end
      index = index + 2
    else
      index = index + 1
    end
  end
  return result
end

local function session_active(session, generation)
  return session.active and sessions[session.view] == session and session.generation == generation
end

local function clear_buffer(session, bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_clear_namespace, bufnr, session.namespace, 0, -1) end
end

local function scope_working_tree_windows(session)
  if session.base_mode ~= "working-tree" then return end
  local tabs = require("core.workspace_tabs")
  local wins = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local in_diffview = tabs.kind(vim.api.nvim_win_get_tabpage(win)) == "diffview"
    if not in_diffview or vim.api.nvim_win_get_config(win).relative ~= "" then
      wins[#wins + 1] = win
    end
  end
  -- Diffview can show the actual editor buffer in its right-hand pane.
  -- Keep inline deletions out of that pane so its side-by-side alignment stays intact.
  vim.api.nvim__ns_set(session.namespace, { wins = wins })
end

local function common_changed_span(old_line, new_line)
  local old_length, new_length = #old_line, #new_line
  local prefix = 0
  while prefix < old_length and prefix < new_length and old_line:byte(prefix + 1) == new_line:byte(prefix + 1) do
    prefix = prefix + 1
  end

  -- Extmark columns are byte indices. Avoid starting inside a UTF-8 sequence.
  while prefix > 0 do
    local byte = new_line:byte(prefix + 1)
    if not byte or byte < 0x80 or byte >= 0xC0 then break end
    prefix = prefix - 1
  end

  local suffix = 0
  while
    suffix < old_length - prefix
    and suffix < new_length - prefix
    and old_line:byte(old_length - suffix) == new_line:byte(new_length - suffix)
  do
    suffix = suffix + 1
  end
  while suffix > 0 do
    local start = new_length - suffix + 1
    local byte = new_line:byte(start)
    if not byte or byte < 0x80 or byte >= 0xC0 then break end
    suffix = suffix - 1
  end

  local finish = new_length - suffix
  if finish <= prefix then return end
  return prefix, finish
end

local function mark_line(session, bufnr, row, group)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, session.namespace, row, 0, {
    end_row = row + 1,
    hl_group = group,
    hl_eol = true,
    priority = 200,
  })
end

local function mark_inline(session, bufnr, row, old_line, new_line)
  local start_col, end_col = common_changed_span(old_line, new_line)
  if not start_col then return end
  pcall(vim.api.nvim_buf_set_extmark, bufnr, session.namespace, row, start_col, {
    end_col = end_col,
    hl_group = "DiffText",
    priority = 210,
  })
end

local function mark_deleted(session, bufnr, base_lines, start_line, count, target_line, current_count)
  local virtual_lines = {}
  for index = start_line, start_line + count - 1 do
    virtual_lines[#virtual_lines + 1] = { { "- " .. (base_lines[index] or ""), "DiffDelete" } }
  end
  if #virtual_lines == 0 then return end

  local above = target_line <= current_count
  local row = above and math.max(target_line - 1, 0) or math.max(current_count - 1, 0)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, session.namespace, row, 0, {
    virt_lines = virtual_lines,
    virt_lines_above = above,
    priority = 200,
    strict = false,
  })
end

local function render(session, bufnr, base_lines)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then return end
  clear_buffer(session, bufnr)
  session.buffers[bufnr] = true
  if session.hidden then return end

  local current_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #current_lines > MAX_FILE_LINES or #base_lines > MAX_FILE_LINES or vim.bo[bufnr].binary then return end

  local hunks = vim.text.diff(
    table.concat(base_lines, "\n"),
    table.concat(current_lines, "\n"),
    require("core.diff").indices_options()
  )

  for _, hunk in ipairs(hunks) do
    local old_start, old_count, new_start, new_count = unpack(hunk)
    local paired = math.min(old_count, new_count)

    for offset = 0, new_count - 1 do
      local row = new_start + offset - 1
      local group = offset < paired and "DiffChange" or "DiffAdd"
      mark_line(session, bufnr, row, group)
      if offset < paired then
        mark_inline(session, bufnr, row, base_lines[old_start + offset] or "", current_lines[new_start + offset] or "")
      end
    end

    if old_count > 0 then mark_deleted(session, bufnr, base_lines, old_start, old_count, new_start, #current_lines) end
  end
end

local function eligible_missing_blob(session, relative, generation, callback)
  local cached = session.eligible[relative]
  if cached ~= nil then
    callback(cached)
    return
  end
  run_git(session, { "ls-files", "--cached", "--others", "--exclude-standard", "--", relative }, function(result)
    if not session_active(session, generation) then return end
    local eligible = result.code == 0 and vim.trim(result.stdout or "") ~= ""
    session.eligible[relative] = eligible
    callback(eligible)
  end)
end

local function get_base_lines(session, relative, generation, callback)
  local oldpath = session.oldpaths[relative] or relative
  local key = session.base .. ":" .. oldpath
  local cached = session.blobs[key]
  if cached then
    if cached.loading then
      cached.callbacks[#cached.callbacks + 1] = callback
    else
      callback(cached.lines)
    end
    return
  end

  cached = { loading = true, callbacks = { callback } }
  session.blobs[key] = cached
  run_git(session, { "show", session.base .. ":" .. oldpath }, function(result)
    if not session_active(session, generation) then return end

    local function finish(lines)
      cached.loading = false
      cached.lines = lines
      local callbacks = cached.callbacks
      cached.callbacks = nil
      for _, pending in ipairs(callbacks) do
        pending(lines)
      end
    end

    if result.code == 0 and not (result.stdout or ""):find("%z") then
      finish(split_lines(result.stdout or ""))
      return
    end
    if result.code == 0 then
      finish(nil)
      return
    end

    eligible_missing_blob(session, relative, generation, function(eligible) finish(eligible and {} or nil) end)
  end)
end

local function update_session_buffer(session, bufnr)
  local relative = relative_path(session, bufnr)
  if not relative or not session.base then
    clear_buffer(session, bufnr)
    return
  end

  local generation = session.generation
  local preview = previews[bufnr]
  session.buffers[bufnr] = true
  if session.hidden then
    clear_buffer(session, bufnr)
    return
  end
  get_base_lines(session, relative, generation, function(base_lines)
    if not session_active(session, generation) then return end
    if previews[bufnr] ~= preview then return end
    local current_relative = relative_path(session, bufnr)
    if current_relative ~= relative then return end
    if base_lines then
      render(session, bufnr, base_lines)
    else
      clear_buffer(session, bufnr)
    end
  end)
end

local function schedule_session_buffer(session, bufnr)
  session.update_tokens[bufnr] = (session.update_tokens[bufnr] or 0) + 1
  local token = session.update_tokens[bufnr]
  vim.defer_fn(function()
    if session.active and session.update_tokens[bufnr] == token then update_session_buffer(session, bufnr) end
  end, UPDATE_DELAY_MS)
end

local function scan_loaded_buffers(session)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if relative_path(session, bufnr) then update_session_buffer(session, bufnr) end
  end
end

local function notify_failure(detail)
  require("core.notify").notify("diffview_review_highlight_failed", vim.trim(detail or ""))
end

local function resolve_base(session, generation, callback)
  if session.base_mode == "merge-base" then
    run_git(session, { "merge-base", session.base_ref, "HEAD" }, callback)
  elseif session.base_mode == "working-tree" then
    run_git(session, { "rev-parse", "--verify", "--quiet", session.base_ref .. "^{commit}" }, function(result)
      if not session_active(session, generation) then return end
      if result.code == 1 and (result.stderr or "") == "" then
        -- Git's empty tree is the baseline before the first commit.
        run_git(session, { "hash-object", "-t", "tree", "--stdin" }, callback, "")
      else
        callback(result)
      end
    end)
  else
    run_git(session, { "rev-parse", "--verify", session.base_ref .. "^{commit}" }, callback)
  end
end

function M.refresh(view)
  local session = sessions[view]
  if not session then return false end

  session.generation = session.generation + 1
  local generation = session.generation
  session.base = nil
  session.oldpaths = {}
  session.blobs = {}
  session.eligible = {}
  for bufnr in pairs(session.buffers) do
    clear_buffer(session, bufnr)
  end

  resolve_base(session, generation, function(result)
    if not session_active(session, generation) then return end
    local base = result.code == 0 and vim.trim(result.stdout or "") or ""
    if base == "" then
      local detail = vim.trim(result.stderr or "")
      notify_failure(detail ~= "" and detail or ("Could not resolve review base " .. session.base_ref))
      return
    end
    run_git(session, { "diff", "--name-status", "-z", "--find-renames", base, "--" }, function(diff_result)
      if not session_active(session, generation) then return end
      if diff_result.code == 0 then session.oldpaths = parse_rename_map(diff_result.stdout or "") end
      -- Publish the base with its rename map so a toggle cannot cache a renamed path as an addition.
      session.base = base
      scan_loaded_buffers(session)
    end)
  end)
  return true
end

function M.start(view, opts)
  if not view or not opts or not opts.root or not opts.base or opts.base == "" then return false end
  local root = normalize_root(opts.root)

  for other_view, session in pairs(sessions) do
    if other_view ~= view and session.root == root then M.stop(other_view) end
  end
  if sessions[view] then M.stop(view) end

  next_session_id = next_session_id + 1
  local session = {
    id = next_session_id,
    view = view,
    root = root,
    base_ref = opts.base,
    base_mode = opts.base_mode or "merge-base",
    base = nil,
    namespace = vim.api.nvim_create_namespace("diffview_branch_review_" .. next_session_id),
    generation = 0,
    active = true,
    oldpaths = {},
    blobs = {},
    eligible = {},
    buffers = {},
    hidden = false,
    update_tokens = {},
  }
  sessions[view] = session
  scope_working_tree_windows(session)

  if view.emitter and type(view.emitter.on) == "function" then
    view.emitter:on("files_updated", function()
      if sessions[view] == session then M.refresh(view) end
    end)
  end

  M.refresh(view)
  return true
end

function M.stop(view)
  local session = sessions[view]
  if not session then return false end
  sessions[view] = nil
  session.active = false
  session.generation = session.generation + 1
  for bufnr in pairs(session.buffers) do
    clear_buffer(session, bufnr)
  end
  if session.base_mode == "working-tree" then vim.api.nvim__ns_set(session.namespace, { wins = {} }) end
  return true
end

function M.toggle_all(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local target
  for _, session in pairs(sessions) do
    if relative_path(session, bufnr) then
      target = session
      break
    end
  end

  if not target then
    local ok, lib = pcall(require, "diffview.lib")
    local view = ok and lib.get_current_view() or nil
    target = view and sessions[view] or nil
  end
  if not target then return false, nil end

  target.hidden = not target.hidden
  if target.hidden then
    for buffer in pairs(target.buffers) do
      clear_buffer(target, buffer)
    end
  else
    scan_loaded_buffers(target)
  end
  return true, target.hidden
end

function M.update_buffer(bufnr)
  for _, session in pairs(sessions) do
    if relative_path(session, bufnr) then schedule_session_buffer(session, bufnr) end
  end
end

-- Picker scratch buffers have no file name. Associate them with the displayed
-- path only while that exact preview is current, including across Git callbacks.
function M.clear_preview(bufnr)
  if not bufnr or not previews[bufnr] then return end
  previews[bufnr] = nil
  for _, session in pairs(sessions) do
    clear_buffer(session, bufnr)
    session.buffers[bufnr] = nil
    session.update_tokens[bufnr] = nil
  end
end

function M.preview(bufnr, path, valid)
  M.clear_preview(bufnr)
  if not valid() then return end
  previews[bufnr] = { path = canonical_path(path), valid = valid }
  for _, session in pairs(sessions) do
    if relative_path(session, bufnr) then update_session_buffer(session, bufnr) end
  end
end

local group = vim.api.nvim_create_augroup("DiffviewBranchReviewHighlights", { clear = true })
vim.api.nvim_create_autocmd({ "WinNew", "TabNewEntered" }, {
  group = group,
  desc = "Limit inline working-tree highlights to editor and picker windows",
  callback = function()
    for _, session in pairs(sessions) do
      scope_working_tree_windows(session)
    end
  end,
})
vim.api.nvim_create_autocmd(
  { "BufReadPost", "BufEnter", "BufWritePost", "TextChanged", "TextChangedI", "BufFilePost" },
  {
    group = group,
    desc = "Refresh active Diffview branch review highlights",
    callback = function(args) M.update_buffer(args.buf) end,
  }
)
vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  desc = "Forget closed Diffview branch review buffers",
  callback = function(args)
    previews[args.buf] = nil
    for _, session in pairs(sessions) do
      session.buffers[args.buf] = nil
      session.update_tokens[args.buf] = nil
    end
  end,
})

M._test = {
  parse_rename_map = parse_rename_map,
  session = function(view) return sessions[view] end,
  render = render,
}

return M
