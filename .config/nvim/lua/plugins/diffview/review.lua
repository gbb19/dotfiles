-- Persistent, content-aware review state for Diffview file entries.

local M = {}

local SCHEMA_VERSION = 1
local MAX_FINGERPRINT_JOBS = 4
local sessions = setmetatable({}, { __mode = "k" })
local storage_root_override

local function normalize(path)
  if type(path) ~= "string" or path == "" then return "" end
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function storage_root()
  return storage_root_override
    or vim.fs.joinpath(vim.fn.stdpath("state"), "diffview-review")
end

local function ensure_directory(path)
  if vim.fn.isdirectory(path) == 0 then
    local created = vim.fn.mkdir(path, "p", 448)
    if created == 0 and vim.fn.isdirectory(path) == 0 then
      return false, "could not create " .. path
    end
  end
  pcall(vim.uv.fs_chmod, path, 448) -- 0700
  return true
end

local function read_file(path)
  local fd = vim.uv.fs_open(path, "r", 384)
  if not fd then return nil end
  local stat = vim.uv.fs_fstat(fd)
  local contents = stat and vim.uv.fs_read(fd, stat.size, 0) or nil
  vim.uv.fs_close(fd)
  return contents
end

local function atomic_write(path, contents)
  local ok, directory_error = ensure_directory(vim.fs.dirname(path))
  if not ok then return false, directory_error end

  local temporary = ("%s.tmp.%d.%d"):format(path, vim.fn.getpid(), vim.uv.hrtime())
  local fd, open_error = vim.uv.fs_open(temporary, "w", 384)
  if not fd then return false, tostring(open_error) end
  local written, write_error = vim.uv.fs_write(fd, contents, -1)
  if written == #contents then pcall(vim.uv.fs_fsync, fd) end
  vim.uv.fs_close(fd)
  if written ~= #contents then
    pcall(vim.uv.fs_unlink, temporary)
    return false, tostring(write_error or "incomplete write")
  end

  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then
    pcall(vim.uv.fs_unlink, temporary)
    return false, tostring(rename_error or "could not replace review state")
  end
  pcall(vim.uv.fs_chmod, path, 384) -- 0600
  return true
end

local function empty_state(session)
  return {
    version = SCHEMA_VERSION,
    repository = session.common_dir,
    branch = session.branch,
    comparison = session.comparison,
    files = {},
  }
end

local function read_state(session)
  local contents = read_file(session.path)
  if not contents then return empty_state(session) end
  local ok, decoded = pcall(vim.json.decode, contents)
  if not ok
    or type(decoded) ~= "table"
    or decoded.version ~= SCHEMA_VERSION
    or type(decoded.files) ~= "table"
  then
    return empty_state(session)
  end
  decoded.repository = session.common_dir
  decoded.branch = session.branch
  decoded.comparison = session.comparison
  return decoded
end

local function acquire_lock(path)
  local ok, directory_error = ensure_directory(vim.fs.dirname(path))
  if not ok then return nil, directory_error end
  local lock = path .. ".lock"
  local deadline = vim.uv.hrtime() + 750 * 1000000
  repeat
    if vim.uv.fs_mkdir(lock, 448) then return lock end
    local stat = vim.uv.fs_stat(lock)
    local modified = stat and stat.mtime and stat.mtime.sec
    if modified and os.time() - modified > 30 then pcall(vim.uv.fs_rmdir, lock) end
    if vim.uv.hrtime() >= deadline then break end
    vim.wait(15)
  until false
  return nil, "review state is busy; try again"
end

local function update_state(session, mutate)
  local lock, lock_error = acquire_lock(session.path)
  if not lock then return false, lock_error end

  local ok, result, detail = xpcall(function()
    local state = read_state(session)
    mutate(state)
    state.updated_at = os.time()
    local encoded = vim.json.encode(state)
    local wrote, write_error = atomic_write(session.path, encoded)
    if not wrote then return false, write_error end
    session.state = state
    return true
  end, debug.traceback)
  pcall(vim.uv.fs_rmdir, lock)
  if not ok then return false, result end
  return result, detail
end

local function run_git(root, args, callback)
  local command = { "git" }
  vim.list_extend(command, args)
  local ok, process = pcall(vim.system, command, { cwd = root, text = true }, vim.schedule_wrap(callback))
  if not ok then
    vim.schedule(function()
      callback({ code = -1, stdout = "", stderr = tostring(process) })
    end)
  end
end

local function entry_key(file)
  return vim.fn.sha256(table.concat({
    tostring(file.kind or "working"),
    tostring(file.oldpath or ""),
    tostring(file.path or ""),
  }, "\0"))
end

local function local_identity(root, path, callback)
  run_git(root, { "hash-object", "--no-filters", "--", path }, function(result)
    if result.code ~= 0 then
      callback("MISSING")
      return
    end
    local absolute = vim.fs.joinpath(root, path)
    local stat = vim.uv.fs_lstat(absolute)
    local permissions = vim.fn.getfperm(absolute)
    callback(table.concat({
      "LOCAL",
      vim.trim(result.stdout or ""),
      stat and stat.type or "missing",
      permissions ~= "" and permissions or "---------",
    }, ":"))
  end)
end

local function committed_identity(root, rev, path, callback)
  run_git(root, { "ls-tree", tostring(rev.commit), "--", path }, function(result)
    local line = result.code == 0 and vim.trim(result.stdout or "") or ""
    callback(line ~= "" and ("COMMIT:" .. line) or "MISSING")
  end)
end

local function staged_identity(root, rev, path, callback)
  run_git(root, { "ls-files", "--stage", "--", path }, function(result)
    if result.code ~= 0 then
      callback("MISSING")
      return
    end
    local wanted = tonumber(rev.stage) or 0
    for line in (result.stdout or ""):gmatch("[^\r\n]+") do
      local stage = tonumber(line:match("^%d+%s+%x+%s+(%d)"))
      if stage == wanted then
        callback("STAGE:" .. line)
        return
      end
    end
    callback("MISSING")
  end)
end

local function endpoint_identity(root, rev, path, callback)
  if type(rev) ~= "table" then
    callback("MISSING")
  elseif rev.commit then
    committed_identity(root, rev, path, callback)
  elseif rev.stage ~= nil then
    staged_identity(root, rev, path, callback)
  else
    local_identity(root, path, callback)
  end
end

local function fingerprint(root, file, callback)
  local revs = file.revs or {}
  local endpoints = {}
  for _, symbol in ipairs({ "a", "b", "c", "d" }) do
    if revs[symbol] then
      local path = symbol == "a" and file.oldpath and file.oldpath ~= ""
          and file.oldpath
        or file.path
      endpoints[#endpoints + 1] = {
        symbol = symbol,
        rev = revs[symbol],
        path = path,
      }
    end
  end

  if #endpoints == 0 then
    callback(nil, "file entry has no revisions")
    return
  end

  local identities = {}
  local remaining = #endpoints
  for _, endpoint in ipairs(endpoints) do
    endpoint_identity(root, endpoint.rev, endpoint.path, function(identity)
      identities[endpoint.symbol] = identity
      remaining = remaining - 1
      if remaining == 0 then
        callback(vim.fn.sha256(table.concat({
          tostring(file.kind or "working"),
          tostring(file.status or ""),
          tostring(file.oldpath or ""),
          tostring(file.path or ""),
          identities.a or "",
          identities.b or "",
          identities.c or "",
          identities.d or "",
        }, "\0")))
      end
    end)
  end
end

local function files(view)
  if not view
    or not view.panel
    or type(view.panel.ordered_file_list) ~= "function"
  then
    return {}
  end
  local ok, result = pcall(view.panel.ordered_file_list, view.panel)
  return ok and type(result) == "table" and result or {}
end

function M.supports(view)
  return type(view) == "table"
    and type(view.left) == "table"
    and type(view.right) == "table"
    and type(view.files) == "table"
    and type(view.panel) == "table"
    and type(view.panel.ordered_file_list) == "function"
    and type(view.adapter) == "table"
    and type(view.adapter.ctx) == "table"
    and type(view.adapter.ctx.toplevel) == "string"
end

local function session_for(view)
  local session = sessions[view]
  if session then return session end
  session = {
    root = normalize(view.adapter.ctx.toplevel),
    comparison = view.rev_arg and vim.trim(view.rev_arg) ~= "" and view.rev_arg or "WORKTREE",
    ready = false,
    resolving = false,
    waiters = {},
    state = { files = {} },
    valid = {},
    current_files = {},
    generation = 0,
    validating = false,
  }
  sessions[view] = session
  return session
end

local function finish_context(session, common_dir, branch)
  session.common_dir = normalize(common_dir)
  session.branch = vim.trim(branch or "") ~= "" and vim.trim(branch) or "DETACHED"
  session.id = vim.fn.sha256(table.concat({
    session.common_dir,
    session.branch,
    session.comparison,
  }, "\0"))
  session.path = vim.fs.joinpath(storage_root(), session.id .. ".json")
  session.state = read_state(session)
  session.ready = true
  session.resolving = false
  local waiters = session.waiters
  session.waiters = {}
  for _, waiter in ipairs(waiters) do waiter(session) end
end

local function with_context(view, callback)
  local session = session_for(view)
  if session.ready then
    callback(session)
    return
  end
  session.waiters[#session.waiters + 1] = callback
  if session.resolving then return end
  session.resolving = true

  run_git(session.root, { "rev-parse", "--path-format=absolute", "--git-common-dir" }, function(common)
    local common_dir = common.code == 0 and vim.trim(common.stdout or "") or session.root
    run_git(session.root, { "symbolic-ref", "--quiet", "--short", "HEAD" }, function(branch)
      if branch.code == 0 and vim.trim(branch.stdout or "") ~= "" then
        finish_context(session, common_dir, branch.stdout)
        return
      end
      run_git(session.root, { "rev-parse", "--verify", "HEAD" }, function(head)
        local identity = head.code == 0 and ("DETACHED:" .. vim.trim(head.stdout or "")) or "DETACHED"
        finish_context(session, common_dir, identity)
      end)
    end)
  end)
end

local function changed(session)
  if session.on_change then pcall(session.on_change, session) end
end

local function validate_candidates(view, session, candidates, generation, callback)
  local next_index = 1
  local active = 0
  local stale = {}

  local function complete()
    if generation ~= session.generation then return end
    if #stale > 0 then
      local stale_records = {}
      for _, item in ipairs(stale) do stale_records[item.key] = item.fingerprint end
      update_state(session, function(state)
        for key, old_fingerprint in pairs(stale_records) do
          local record = state.files[key]
          if record and record.fingerprint == old_fingerprint then state.files[key] = nil end
        end
      end)
    end
    session.validating = false
    changed(session)
    if callback then callback(session) end
  end

  local launch
  launch = function()
    if generation ~= session.generation then return end
    while active < MAX_FINGERPRINT_JOBS and next_index <= #candidates do
      local item = candidates[next_index]
      next_index = next_index + 1
      active = active + 1
      fingerprint(session.root, item.file, function(current, error)
        active = active - 1
        if generation ~= session.generation then return end
        local record = session.state.files[item.key]
        if current and record and record.fingerprint == current then
          session.valid[item.key] = true
        elseif record then
          stale[#stale + 1] = {
            key = item.key,
            fingerprint = record.fingerprint,
            error = error,
          }
        end
        if next_index > #candidates and active == 0 then complete() else launch() end
      end)
    end
    if #candidates == 0 then complete() end
  end
  launch()
end

function M.refresh(view, callback)
  if not M.supports(view) then
    if callback then callback(nil) end
    return
  end
  with_context(view, function(session)
    -- Re-read on every refresh so another Neovim process reviewing the same
    -- branch/comparison can contribute marks without a restart.
    session.state = read_state(session)
    session.generation = session.generation + 1
    local generation = session.generation
    session.validating = true
    session.valid = {}
    session.current_files = files(view)
    changed(session)

    local candidates = {}
    for _, file in ipairs(session.current_files) do
      local key = entry_key(file)
      if session.state.files[key] then
        candidates[#candidates + 1] = { key = key, file = file }
      end
    end
    validate_candidates(view, session, candidates, generation, callback)
  end)
end

function M.attach(view, on_change)
  if not M.supports(view) then return false end
  local session = session_for(view)
  session.on_change = on_change
  if not session.attached and view.emitter and type(view.emitter.on) == "function" then
    session.attached = true
    view.emitter:on("files_updated", function()
      vim.schedule(function()
        if sessions[view] then M.refresh(view) end
      end)
    end)
  end
  M.refresh(view)
  return true
end

function M.detach(view)
  local session = sessions[view]
  if session then session.on_change = nil end
  sessions[view] = nil
end

function M.is_reviewed(view, file)
  local session = sessions[view]
  return session ~= nil and session.valid[entry_key(file)] == true
end

function M.progress(view)
  local session = sessions[view]
  if not session then return 0, #files(view), false end
  local reviewed = 0
  for _, file in ipairs(session.current_files) do
    if session.valid[entry_key(file)] then reviewed = reviewed + 1 end
  end
  return reviewed, #session.current_files, session.validating
end

function M.unreviewed(view)
  local session = sessions[view]
  local result = {}
  for _, file in ipairs(session and session.current_files or files(view)) do
    if not (session and session.valid[entry_key(file)]) then result[#result + 1] = file end
  end
  return result
end

function M.next_unreviewed(view, current)
  local list = files(view)
  if #list == 0 then return nil end
  local session = sessions[view]
  local current_key = current and entry_key(current)
  local current_index = 0
  for index, file in ipairs(list) do
    if entry_key(file) == current_key then current_index = index end
  end
  for offset = 1, #list do
    local candidate = list[((current_index + offset - 1) % #list) + 1]
    if not (session and session.valid[entry_key(candidate)]) then return candidate end
  end
end

function M.toggle(view, file, callback)
  if not M.supports(view) or not file then
    callback(false, "no reviewable Diffview file")
    return
  end
  with_context(view, function(session)
    fingerprint(session.root, file, function(current, fingerprint_error)
      if not current then
        callback(false, fingerprint_error or "could not fingerprint the diff")
        return
      end
      local key = entry_key(file)
      local reviewed
      local ok, write_error = update_state(session, function(state)
        local record = state.files[key]
        if record and record.fingerprint == current then
          state.files[key] = nil
          reviewed = false
        else
          state.files[key] = {
            path = file.path,
            oldpath = file.oldpath,
            kind = file.kind,
            status = file.status,
            fingerprint = current,
            reviewed_at = os.time(),
          }
          reviewed = true
        end
      end)
      if not ok then
        callback(false, write_error)
        return
      end
      session.valid[key] = reviewed or nil
      changed(session)
      callback(reviewed, nil)
    end)
  end)
end

function M.remember(view, file)
  local session = sessions[view]
  if not session or not session.ready or not file then return end
  local key = entry_key(file)
  update_state(session, function(state) state.resume_key = key end)
end

function M.resume_file(view)
  local session = sessions[view]
  local resume_key = session and session.state.resume_key
  if not resume_key then return nil end
  for _, file in ipairs(session.current_files) do
    if entry_key(file) == resume_key then return file end
  end
end

M._test = {
  entry_key = entry_key,
  fingerprint = fingerprint,
  reset_runtime = function() sessions = setmetatable({}, { __mode = "k" }) end,
  set_storage_root = function(path) storage_root_override = path end,
  state_path = function(view)
    local session = sessions[view]
    return session and session.path or nil
  end,
}

return M
