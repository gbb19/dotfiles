-- In-memory database result ownership and pane presentation.

local M = {}
local state = require("plugins.database.state")

local result_filetypes = {
  database_result = true,
  database_explain = true,
}

local function normalize_source_path(path)
  if type(path) ~= "string" or path == "" then return "" end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function source_identity(source_buf, source_path)
  if source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    local buffer_path = vim.api.nvim_buf_get_name(source_buf)
    if buffer_path ~= "" then source_path = buffer_path end
  end
  source_path = normalize_source_path(source_path)
  local key = source_path ~= "" and source_path or ("buffer:%s"):format(tostring(source_buf or "unknown"))
  return key, source_path
end

local function slug(value)
  value = vim.trim(tostring(value or "result"))
  value = value:gsub("[^%w%s_-]", ""):gsub("%s+", "-"):gsub("-+", "-")
  return value ~= "" and value or "result"
end

local function result_uri(entry)
  local owner = entry.owner
  local source = owner.source_path ~= "" and vim.fn.fnamemodify(owner.source_path, ":t:r") or owner.key
  return ("database-result://%s-%s/%03d-%s"):format(
    slug(source),
    tostring(owner.source_buf or 0),
    entry.counter,
    slug(entry.title)
  )
end

local function valid_entry(entry) return entry and vim.api.nvim_buf_is_valid(entry.bufnr) end

local function compact_owner(owner)
  owner.pending = owner.pending or {}
  local entries = {}
  for _, entry in ipairs(owner.entries) do
    if valid_entry(entry) then
      entries[#entries + 1] = entry
    else
      state.entries_by_buf[entry.bufnr] = nil
    end
  end
  owner.entries = entries
  if not valid_entry(owner.active) then owner.active = next(owner.pending) == nil and entries[#entries] or nil end
  return owner
end

local function history_limit()
  local configured = tonumber(vim.g.database_max_history)
  if configured and configured >= 1 then return math.floor(configured) end
  return 10
end

local function enforce_history_limit(owner)
  state.is_deleting_result = true
  while #owner.entries > history_limit() do
    local expired = table.remove(owner.entries, 1)
    state.entries_by_buf[expired.bufnr] = nil
    if vim.api.nvim_buf_is_valid(expired.bufnr) then pcall(vim.api.nvim_buf_delete, expired.bufnr, { force = true }) end
  end
  state.is_deleting_result = false
end

---@param source_buf? integer
---@param source_path? string
---@param create? boolean
---@return DatabaseResultOwner|nil
function M.owner(source_buf, source_path, create)
  local key, normalized_path = source_identity(source_buf, source_path)
  local owner = state.owners[key]
  if not owner and source_buf then
    for existing_key, candidate in pairs(state.owners) do
      if candidate.source_buf == source_buf then
        owner = candidate
        if existing_key ~= key then
          state.owners[existing_key] = nil
          state.owners[key] = owner
          state.user_closed_by_sql[key] = state.user_closed_by_sql[existing_key]
          state.user_closed_by_sql[existing_key] = nil
          owner.key = key
          owner.source_path = normalized_path
        end
        break
      end
    end
  end
  if not owner and create then
    owner = {
      key = key,
      source_buf = source_buf,
      source_path = normalized_path,
      counter = 0,
      pending = {},
      entries = {},
      active = nil,
    }
    state.owners[key] = owner
  elseif owner and source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    owner.source_buf = source_buf
  end
  return owner and compact_owner(owner) or nil
end

---@param source_buf? integer
---@param source_path? string
---@return DatabaseResultRequest
function M.reserve(source_buf, source_path)
  local owner = assert(M.owner(source_buf, source_path, true))
  owner.counter = owner.counter + 1
  owner.pending[owner.counter] = true
  return {
    owner = owner,
    counter = owner.counter,
  }
end

local function has_pending_after(owner, counter)
  for pending_counter in pairs(owner.pending) do
    if pending_counter > counter then return true end
  end
  return false
end

---@param request DatabaseResultRequest
---@param opts? { open?: boolean }
---@return DatabaseResultEntry|nil
function M.release(request, opts)
  opts = opts or {}
  local owner = request and request.owner
  if not owner then return nil end
  owner = compact_owner(owner)
  owner.pending[request.counter] = nil

  local candidate = owner.entries[#owner.entries]
  if not candidate or has_pending_after(owner, candidate.counter) then return nil end
  local changed = owner.active ~= candidate
  owner.active = candidate
  if changed and opts.open ~= false then M.show(candidate) end
  return candidate
end

---@param bufnr? integer
---@return DatabaseResultEntry|nil
function M.entry(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local entry = state.entries_by_buf[bufnr]
  return valid_entry(entry) and entry or nil
end

---@param bufnr? integer
---@return DatabaseResultOwner|nil
function M.owner_for_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local entry = M.entry(bufnr)
  if entry then return compact_owner(entry.owner) end
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "sql" then return nil end
  return M.owner(bufnr, vim.api.nvim_buf_get_name(bufnr), false)
end

---@param bufnr? integer
---@return DatabaseResultEntry[]
function M.entries(bufnr)
  local owner = M.owner_for_buffer(bufnr)
  return owner and owner.entries or {}
end

---@param source_buf integer
---@return DatabaseResultEntry|nil
function M.active_for_source(source_buf)
  local owner = M.owner(source_buf, vim.api.nvim_buf_get_name(source_buf), false)
  return owner and owner.active or nil
end

---@param bufnr? integer
---@return boolean
function M.is_result_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return vim.api.nvim_buf_is_valid(bufnr) and result_filetypes[vim.bo[bufnr].filetype] == true and M.entry(bufnr) ~= nil
end

---Safely set a result buffer into a window while preserving winfixbuf.
---@param win integer
---@param target_buf integer
---@return boolean
function M.set_win_buf_safely(win, target_buf)
  if not win or win == 0 then win = vim.api.nvim_get_current_win() end
  if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(target_buf) then return false end

  local was_fixed = vim.wo[win].winfixbuf
  if was_fixed then vim.wo[win].winfixbuf = false end
  local ok = pcall(vim.api.nvim_win_set_buf, win, target_buf)
  if vim.api.nvim_win_is_valid(win) then
    vim.wo[win].winfixbuf = M.is_result_buffer(target_buf) or was_fixed
    if M.is_result_buffer(target_buf) then vim.wo[win].wrap = false end
  end
  return ok
end

---@return integer|nil
function M.result_window()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) and M.is_result_buffer(vim.api.nvim_win_get_buf(win)) then return win end
  end
end

---Show an existing result in the reusable result pane.
---@param target DatabaseResultEntry|integer
---@param opts? { focus?: boolean }
---@return integer|nil win
function M.show(target, opts)
  opts = opts or {}
  local entry = type(target) == "table" and target or M.entry(target)
  if not valid_entry(entry) then return nil end
  entry.owner.active = entry
  state.user_closed_by_sql[entry.owner.key] = nil

  local original_win = vim.api.nvim_get_current_win()
  local target_wins = vim.fn.win_findbuf(entry.bufnr)
  local win = target_wins[1] or M.result_window()
  if win then
    M.set_win_buf_safely(win, entry.bufnr)
  else
    vim.cmd("vertical split")
    win = vim.api.nvim_get_current_win()
    M.set_win_buf_safely(win, entry.bufnr)
  end

  if opts.focus then
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_set_current_win(win) end
  elseif vim.api.nvim_win_is_valid(original_win) then
    vim.api.nvim_set_current_win(original_win)
  end
  return win
end

---@param source_buf integer
---@return boolean
function M.is_source_active(source_buf)
  if not vim.api.nvim_buf_is_valid(source_buf) then return false end
  local current = vim.api.nvim_get_current_buf()
  if current == source_buf then return true end
  local entry = M.entry(current)
  return entry ~= nil and entry.owner.source_buf == source_buf
end

---@param opts {
---  source_buf?: integer,
---  source_path?: string,
---  title?: string,
---  lines: string[],
---  runtime?: string,
---  output_bytes?: integer,
---  filetype?: "database_result"|"database_explain",
---  open?: boolean,
---  request?: DatabaseResultRequest,
---}
---@return DatabaseResultEntry
function M.create(opts)
  vim.validate("opts", opts, "table")
  vim.validate("opts.lines", opts.lines, "table")

  local request = opts.request or M.reserve(opts.source_buf, opts.source_path)
  local owner = request.owner
  local entry = {
    bufnr = vim.api.nvim_create_buf(false, true),
    counter = request.counter,
    title = vim.trim(tostring(opts.title or "query")),
    filetype = opts.filetype == "database_explain" and "database_explain" or "database_result",
    runtime = tostring(opts.runtime or ""),
    output_bytes = math.max(0, math.floor(tonumber(opts.output_bytes) or 0)),
    owner = owner,
  }
  if entry.title == "" then entry.title = "query" end

  local insert_at = #owner.entries + 1
  for index, existing in ipairs(owner.entries) do
    if entry.counter < existing.counter then
      insert_at = index
      break
    end
  end
  table.insert(owner.entries, insert_at, entry)
  state.entries_by_buf[entry.bufnr] = entry

  vim.api.nvim_buf_set_name(entry.bufnr, result_uri(entry))
  vim.bo[entry.bufnr].bufhidden = "hide"
  vim.bo[entry.bufnr].buflisted = false
  vim.bo[entry.bufnr].buftype = "nofile"
  vim.bo[entry.bufnr].swapfile = false
  vim.bo[entry.bufnr].undofile = false
  vim.b[entry.bufnr].database_result = true
  vim.b[entry.bufnr].database_result_title = entry.title
  vim.b[entry.bufnr].sql_source_buf = owner.source_buf
  vim.b[entry.bufnr].sql_source_path = owner.source_path
  vim.b[entry.bufnr].db_runtime = entry.runtime
  vim.b[entry.bufnr].db_output_bytes = entry.output_bytes
  vim.b[entry.bufnr].original_lines = vim.deepcopy(opts.lines)
  vim.api.nvim_buf_set_lines(entry.bufnr, 0, -1, false, opts.lines)
  vim.bo[entry.bufnr].filetype = entry.filetype
  vim.bo[entry.bufnr].modified = false
  vim.bo[entry.bufnr].modifiable = false
  vim.bo[entry.bufnr].readonly = true

  M.release(request, { open = opts.open })
  enforce_history_limit(owner)
  return entry
end

---@param bufnr integer
---@return DatabaseResultEntry|nil replacement
function M.remove(bufnr)
  local entry = M.entry(bufnr)
  if not entry then return nil end
  local owner = compact_owner(entry.owner)
  local index
  for i, candidate in ipairs(owner.entries) do
    if candidate == entry then
      index = i
      break
    end
  end
  if not index then return nil end

  table.remove(owner.entries, index)
  state.entries_by_buf[bufnr] = nil
  local replacement = owner.entries[index] or owner.entries[index - 1]
  owner.active = replacement
  if #owner.entries == 0 then state.user_closed_by_sql[owner.key] = true end
  return replacement
end

---@param owner DatabaseResultOwner
---@return integer count
function M.clear(owner)
  owner = compact_owner(owner)
  local entries = {}
  for _, entry in ipairs(owner.entries) do
    entries[#entries + 1] = entry
  end
  owner.entries = {}
  owner.active = nil
  state.user_closed_by_sql[owner.key] = true

  state.is_deleting_result = true
  for _, entry in ipairs(entries) do
    state.entries_by_buf[entry.bufnr] = nil
    if vim.api.nvim_buf_is_valid(entry.bufnr) then pcall(vim.api.nvim_buf_delete, entry.bufnr, { force = true }) end
  end
  state.is_deleting_result = false
  return #entries
end

---@param bufnr integer
---@param title string
---@return boolean
function M.rename(bufnr, title)
  local entry = M.entry(bufnr)
  title = vim.trim(tostring(title or ""))
  if not entry or title == "" then return false end
  entry.title = title
  vim.b[bufnr].database_result_title = title
  vim.api.nvim_buf_set_name(bufnr, result_uri(entry))
  return true
end

---@param source integer|string
---@return boolean
function M.is_user_closed(source)
  local key = type(source) == "number"
      and select(
        1,
        source_identity(source, vim.api.nvim_buf_is_valid(source) and vim.api.nvim_buf_get_name(source) or "")
      )
    or select(1, source_identity(nil, source))
  return state.user_closed_by_sql[key] == true
end

---@param source integer|string
---@param closed boolean
function M.set_user_closed(source, closed)
  local key = type(source) == "number"
      and select(
        1,
        source_identity(source, vim.api.nvim_buf_is_valid(source) and vim.api.nvim_buf_get_name(source) or "")
      )
    or select(1, source_identity(nil, source))
  state.user_closed_by_sql[key] = closed and true or nil
end

function M.open_last()
  local source_buf = vim.api.nvim_get_current_buf()
  local entry = M.active_for_source(source_buf)
  if not entry then
    require("core.notify").notify("db_no_results_in_history")
    return
  end
  M.show(entry)
end

return M
