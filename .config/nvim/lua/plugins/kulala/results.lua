-- Per-source Kulala response buffers and in-session history.

local M = {}
local upstream = require("plugins.kulala.upstream")
local request_context = require("plugins.kulala.request_context")

---@class KulalaResultEntry
---@field bufnr integer
---@field counter integer
---@field title string
---@field response table
---@field owner KulalaResultOwner
---@field view string

---@class KulalaResultOwner
---@field key string
---@field source_buf integer|nil
---@field source_path string
---@field source_label string
---@field counter integer
---@field results KulalaResultEntry[]
---@field active KulalaResultEntry|nil
---@field closed boolean

---@type table<string, KulalaResultOwner>
local owners = {}
---@type table<integer, KulalaResultEntry>
local entries_by_buf = {}
local seen_responses = setmetatable({}, { __mode = "k" })
local registered = false
local history_win
local history_buf
local history_timer
local active_source_key
---@type table<integer, integer>
local pane_buffers = {}
---@type table<integer, boolean>
local released_panes = {}

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Kulala Results" }) end

local function source_path(response)
  if type(response._kulala_source_path) == "string" and response._kulala_source_path ~= "" then
    return vim.fs.normalize(vim.fn.fnamemodify(response._kulala_source_path, ":p"))
  end
  local path = ""
  if type(response.buf) == "number" and vim.api.nvim_buf_is_valid(response.buf) then
    path = vim.api.nvim_buf_get_name(response.buf)
  end
  if path == "" and type(response.buf_name) == "string" then path = response.buf_name end
  if path == "" and type(response.file) == "string" then path = response.file end
  return path ~= "" and vim.fs.normalize(vim.fn.fnamemodify(path, ":p")) or ""
end

local function source_buffer(response, path)
  local bufnr = tonumber(response._kulala_source_buf)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local name = vim.api.nvim_buf_get_name(bufnr)
    if path == "" or (name ~= "" and vim.fs.normalize(vim.fn.fnamemodify(name, ":p")) == path) then return bufnr end
  end
  if type(response._kulala_source_path) == "string" and response._kulala_source_path ~= "" then
    bufnr = vim.fn.bufnr(path)
    if bufnr >= 0 and vim.api.nvim_buf_is_valid(bufnr) then return bufnr end
    return nil
  end
  bufnr = tonumber(response.buf)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then return bufnr end
  if path ~= "" then
    bufnr = vim.fn.bufnr(path)
    if bufnr >= 0 and vim.api.nvim_buf_is_valid(bufnr) then return bufnr end
  end
end

local function source_key_for_buffer(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path ~= "" then return vim.fs.normalize(vim.fn.fnamemodify(path, ":p")) end
  return "buffer:" .. bufnr
end

local function displayed_source_key()
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_is_valid(bufnr) then
    local filetype = vim.bo[bufnr].filetype
    if filetype == "http" or filetype == "rest" then return source_key_for_buffer(bufnr) end
  end
  return active_source_key
end

local function owner_key(response)
  local path = source_path(response)
  if path ~= "" then return path, path end
  return ("buffer:%s"):format(tostring(response.buf or "unknown")), ""
end

local function safe_label(value, fallback)
  value = vim.trim(tostring(value or ""))
  return value ~= "" and value or fallback
end

local function slug(value)
  value = safe_label(value, "request")
  value = value:gsub("[^%w%s_-]", ""):gsub("%s+", "-"):gsub("-+", "-")
  return value ~= "" and value or "request"
end

local function result_uri(entry)
  local owner = entry.owner
  local source = slug(owner.source_label)
  return ("kulala-result://%s-%d/%03d-%s"):format(source, owner.source_buf or 0, entry.counter, slug(entry.title))
end

local function duration_text(duration)
  duration = tonumber(duration)
  if not duration or duration <= 0 then return nil end
  local milliseconds = duration / 1e6
  return milliseconds >= 1000 and ("%.2fs"):format(milliseconds / 1000) or ("%.0fms"):format(milliseconds)
end

local function history_position(entry)
  for index, candidate in ipairs(entry.owner.results) do
    if candidate == entry then return index, #entry.owner.results end
  end
  return 0, #entry.owner.results
end

local function close_history_popup()
  if history_timer then
    if not history_timer:is_closing() then
      history_timer:stop()
      history_timer:close()
    end
    history_timer = nil
  end
  if history_win and vim.api.nvim_win_is_valid(history_win) then vim.api.nvim_win_close(history_win, true) end
  history_win = nil
end

local function show_history_popup(owner, current)
  if not owner or #owner.results == 0 then return end
  close_history_popup()

  history_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[history_buf].buftype = "nofile"
  vim.bo[history_buf].bufhidden = "wipe"
  vim.bo[history_buf].swapfile = false

  local lines = {}
  local current_index = 1
  for index, entry in ipairs(owner.results) do
    local marker = entry == current and "➔" or " "
    lines[index] = ("%s [%d] %s"):format(marker, entry.counter, entry.title)
    if entry == current then current_index = index end
  end

  local max_height = math.max(1, vim.o.lines - 6)
  local height = math.min(#lines, max_height)
  local first = math.max(1, math.min(current_index - math.floor(height / 2), #lines - height + 1))
  local visible = vim.list_slice(lines, first, first + height - 1)
  local highlight_line = current_index - first

  local content_width = 30
  for _, line in ipairs(visible) do
    content_width = math.max(content_width, vim.fn.strdisplaywidth(line))
  end
  local width = math.min(content_width + 4, math.max(1, vim.o.columns - 4))

  vim.api.nvim_buf_set_lines(history_buf, 0, -1, false, visible)
  vim.bo[history_buf].modifiable = false
  history_win = vim.api.nvim_open_win(history_buf, false, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, vim.o.lines - height - 4),
    col = math.max(0, vim.o.columns - width - 4),
    style = "minimal",
    border = "rounded",
    title = " Request History ",
    title_pos = "center",
    focusable = false,
    zindex = 60,
  })

  local namespace = vim.api.nvim_create_namespace("kulala_result_history_popup")
  vim.api.nvim_buf_set_extmark(history_buf, namespace, highlight_line, 0, {
    line_hl_group = "CursorLine",
  })

  local timer = vim.uv.new_timer()
  history_timer = timer
  if timer then
    timer:start(
      2500,
      0,
      vim.schedule_wrap(function()
        if history_timer == timer then
          history_timer = nil
          if history_win and vim.api.nvim_win_is_valid(history_win) then vim.api.nvim_win_close(history_win, true) end
          history_win = nil
        end
        if not timer:is_closing() then timer:close() end
      end)
    )
  end
end

local function summary(entry)
  local response = entry.response
  local index, total = history_position(entry)
  local code = tonumber(response.response_code) or tonumber(response.code)
  local status = code and code > 0 and tostring(code) or (response.status == false and "ERROR" or "—")
  local method = safe_label(response.method, "HTTP"):upper()
  local source = entry.owner.source_path ~= "" and entry.owner.source_path or entry.owner.source_label
  local timing = duration_text(response.duration)
  local lines = {
    ("# %s %s — %s"):format(method, status, entry.title),
    "",
    ("- Source: `%s:%s`"):format(source, tostring(response.line or 1)),
    ("- History: `%d/%d`"):format(index, total),
  }
  if timing then lines[#lines + 1] = ("- Duration: `%s`"):format(timing) end
  return table.concat(lines, "\n")
end

local function stats_view(response)
  local stats = response.stats
  if type(stats) == "table" then
    local markdown = upstream.markdown()
    if markdown and type(markdown.format_stats_table) == "function" then
      return "### Request statistics\n" .. markdown.format_stats_table(stats)
    end
    return "### Request statistics\n```lua\n" .. vim.inspect(stats) .. "\n```"
  end
  return "### Request statistics\n```text\n" .. tostring(stats or "") .. "\n```"
end

local function view_contents(entry)
  local response = entry.response
  local markdown = upstream.markdown() or {}
  local view = entry.view or "body"
  local contents

  if view == "headers" and type(markdown.format_headers_view) == "function" then
    contents = markdown.format_headers_view(response)
  elseif view == "all" and type(markdown.format_headers_body_view) == "function" then
    contents = markdown.format_headers_body_view(response, response.body)
  elseif view == "script" and type(markdown.format_script_output) == "function" then
    contents = markdown.format_script_output(response)
  elseif view == "stats" then
    contents = stats_view(response)
  elseif type(markdown.format_body_view) == "function" then
    contents = markdown.format_body_view(response.body, response)
  else
    contents = "### Response body\n```text\n" .. tostring(response.body or "") .. "\n```"
  end

  return summary(entry) .. "\n\n" .. contents
end

local function render(entry, view)
  if not entry or not vim.api.nvim_buf_is_valid(entry.bufnr) then return end
  if view then entry.view = view end

  local bufnr = entry.bufnr
  vim.bo[bufnr].modifiable = true
  vim.bo[bufnr].readonly = false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(view_contents(entry), "\n", { plain = true }))
  vim.bo[bufnr].filetype = "kulala_result"
  vim.bo[bufnr].syntax = "markdown"
  vim.bo[bufnr].modified = false
  vim.bo[bufnr].modifiable = false
  vim.bo[bufnr].readonly = true
  pcall(vim.treesitter.start, bufnr, "markdown")
end

local function protect_result_window(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "kulala_result" then return end
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(win) then
      released_panes[win] = nil
      pane_buffers[win] = bufnr
      vim.wo[win].winfixbuf = true
    end
  end
end

local function set_win_buf_safely(win, bufnr)
  if not vim.api.nvim_win_is_valid(win) then return false end
  local previous = pane_buffers[win]
  if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "kulala_result" then
    released_panes[win] = nil
    pane_buffers[win] = bufnr
  end
  local fixed = vim.wo[win].winfixbuf
  if fixed then vim.wo[win].winfixbuf = false end
  local ok = pcall(vim.api.nvim_win_set_buf, win, bufnr)
  if not ok then pane_buffers[win] = previous end
  if vim.api.nvim_win_is_valid(win) then vim.wo[win].winfixbuf = true end
  return ok
end

local function restore_result_pane(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "kulala_result" then return end
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    if released_panes[win] then
      released_panes[win] = nil
      pane_buffers[win] = nil
    else
      local expected = pane_buffers[win] or bufnr
      pane_buffers[win] = expected

      vim.schedule(function()
        if
          not vim.api.nvim_win_is_valid(win)
          or pane_buffers[win] ~= expected
          or not vim.api.nvim_buf_is_valid(expected)
          or not vim.api.nvim_buf_is_loaded(expected)
        then
          return
        end
        local current = vim.api.nvim_win_get_buf(win)
        if vim.api.nvim_buf_is_valid(current) and vim.bo[current].filetype == "kulala_result" then return end

        vim.wo[win].winfixbuf = false
        local restored = pcall(vim.api.nvim_win_set_buf, win, expected)
        if vim.api.nvim_win_is_valid(win) then vim.wo[win].winfixbuf = true end
        if restored then render(entries_by_buf[expected]) end
      end)
    end
  end
end

local function close_upstream_ui() upstream.close_response_ui() end

local function result_window()
  for win, expected in pairs(pane_buffers) do
    if
      vim.api.nvim_win_is_valid(win)
      and vim.api.nvim_buf_is_valid(expected)
      and vim.api.nvim_buf_is_loaded(expected)
    then
      return win
    end
    pane_buffers[win] = nil
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local bufnr = vim.api.nvim_win_get_buf(win)
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "kulala_result" then
      pane_buffers[win] = bufnr
      return win
    end
  end
end

local function source_window(owner)
  if owner.source_buf and vim.api.nvim_buf_is_valid(owner.source_buf) then
    return vim.fn.win_findbuf(owner.source_buf)[1]
  end
end

local function show_entry(entry, focus)
  if not entry or not vim.api.nvim_buf_is_valid(entry.bufnr) then return end
  close_history_popup()
  entry.owner.active = entry
  entry.owner.closed = false
  close_upstream_ui()
  render(entry)

  local original_win = vim.api.nvim_get_current_win()
  local wins = vim.fn.win_findbuf(entry.bufnr)
  local win = wins[1] or result_window()
  if win then
    set_win_buf_safely(win, entry.bufnr)
  else
    local anchor = source_window(entry.owner) or original_win
    win = vim.api.nvim_open_win(entry.bufnr, false, { split = "right", win = anchor })
    released_panes[win] = nil
    pane_buffers[win] = entry.bufnr
    vim.wo[win].winfixbuf = true
  end
  if vim.api.nvim_win_is_valid(win) then
    vim.wo[win].foldenable = false
    vim.wo[win].wrap = false
  end

  if focus and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_set_current_win(win)
  elseif vim.api.nvim_win_is_valid(original_win) then
    vim.api.nvim_set_current_win(original_win)
  end
end

local function owner_for_source(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local entry = entries_by_buf[bufnr]
  if entry then return entry.owner end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path ~= "" then
    path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
    return owners[path]
  end
  return owners["buffer:" .. bufnr]
end

local function setup_result_buffer(entry)
  local bufnr = entry.bufnr
  local opts = { buf = bufnr, silent = true }
  vim.b[bufnr].kulala_source_buf = entry.owner.source_buf or 0
  vim.b[bufnr].kulala_source_path = entry.owner.source_path

  vim.keymap.set(
    "n",
    "[b",
    function() M.cycle(-1) end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Previous Result History" })
  )
  vim.keymap.set(
    "n",
    "]b",
    function() M.cycle(1) end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Next Result History" })
  )
  vim.keymap.set(
    "n",
    "<leader>kh",
    M.select_history,
    vim.tbl_extend("force", opts, { desc = "Kulala: Result History" })
  )
  vim.keymap.set(
    "n",
    "<leader>kx",
    function() M.clear_buffer_results(bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Clear Buffer Results" })
  )
  vim.keymap.set(
    "n",
    "<leader>kv",
    function() require("plugins.kulala.examples").browse(bufnr) end,
    vim.tbl_extend("force", opts, { desc = "Kulala: View Examples" })
  )
  vim.keymap.set("n", "<leader>kd", function()
    local current = entries_by_buf[bufnr]
    if current then require("plugins.kulala.examples").save_response(current.response, current.owner.source_buf) end
  end, vim.tbl_extend("force", opts, { desc = "Kulala: Save Result as Example" }))
  vim.keymap.set("n", "<leader>bd", M.delete_current, vim.tbl_extend("force", opts, { desc = "Delete Buffer" }))
  vim.keymap.set("n", "<leader>br", M.rename_current, vim.tbl_extend("force", opts, { desc = "Rename Buffer/File" }))
  vim.keymap.set(
    "n",
    "B",
    function() render(entries_by_buf[bufnr], "body") end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Show Body" })
  )
  vim.keymap.set(
    "n",
    "H",
    function() render(entries_by_buf[bufnr], "headers") end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Show Response Headers" })
  )
  vim.keymap.set(
    "n",
    "A",
    function() render(entries_by_buf[bufnr], "all") end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Show Headers and Body" })
  )
  vim.keymap.set(
    "n",
    "O",
    function() render(entries_by_buf[bufnr], "script") end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Show Script Output" })
  )
  vim.keymap.set(
    "n",
    "S",
    function() render(entries_by_buf[bufnr], "stats") end,
    vim.tbl_extend("force", opts, { desc = "Kulala: Show Stats" })
  )
  vim.keymap.set("n", "<CR>", M.jump_to_source, vim.tbl_extend("force", opts, { desc = "Kulala: Jump to Request" }))
  vim.keymap.set("n", "q", M.close_current, vim.tbl_extend("force", opts, { desc = "Kulala: Close Result Window" }))
end

---@param response table
---@param opts? { open?: boolean }
---@return KulalaResultEntry|nil
function M.capture(response, opts)
  opts = opts or {}
  if type(response) ~= "table" or seen_responses[response] then return nil end
  seen_responses[response] = true

  local visible_key = displayed_source_key()
  local key, path = owner_key(response)
  local response_source_buf = source_buffer(response, path)
  local owner = owners[key]
  if not owner then
    local label = path ~= "" and vim.fn.fnamemodify(path, ":t:r") or ("buffer-" .. tostring(response.buf or "unknown"))
    owner = {
      key = key,
      source_buf = response_source_buf,
      source_path = path,
      source_label = label,
      counter = 0,
      results = {},
      active = nil,
      closed = false,
    }
    owners[key] = owner
  elseif response_source_buf then
    owner.source_buf = response_source_buf
  end

  owner.counter = owner.counter + 1
  local entry = {
    bufnr = vim.api.nvim_create_buf(false, true),
    counter = owner.counter,
    title = safe_label(response.name, safe_label(response.method, "request")),
    response = response,
    owner = owner,
    view = "body",
  }
  owner.results[#owner.results + 1] = entry
  owner.active = entry
  owner.closed = false
  entries_by_buf[entry.bufnr] = entry

  vim.api.nvim_buf_set_name(entry.bufnr, result_uri(entry))
  vim.bo[entry.bufnr].bufhidden = "hide"
  vim.bo[entry.bufnr].buflisted = false
  vim.bo[entry.bufnr].buftype = "nofile"
  vim.bo[entry.bufnr].swapfile = false
  setup_result_buffer(entry)
  render(entry)

  if opts.open ~= false then
    if visible_key == owner.key then
      show_entry(entry, false)
    else
      -- Kulala opens its transient response UI after emitting after_request.
      -- Remove that late response, then reassert only the active source's
      -- managed result (if it already has one).
      close_upstream_ui()
      local visible_owner = visible_key and owners[visible_key] or nil
      local visible_entry = visible_owner and visible_owner.active or nil
      if visible_entry and not visible_owner.closed and vim.api.nvim_buf_is_valid(visible_entry.bufnr) then
        show_entry(visible_entry, false)
      end
    end
  end
  return entry
end

function M.open_latest()
  local owner = owner_for_source(vim.api.nvim_get_current_buf())
  local entry = owner and owner.results[#owner.results] or nil
  if not entry then
    notify("kulala_result_none")
    return
  end
  show_entry(entry, false)
end

function M.cycle(direction)
  local current = entries_by_buf[vim.api.nvim_get_current_buf()]
  if not current then return end
  local owner = current.owner
  local index = select(1, history_position(current))
  if index == 0 or #owner.results == 0 then return end

  local target = index + direction
  if target < 1 then target = #owner.results end
  if target > #owner.results then target = 1 end
  local entry = owner.results[target]
  if not entry or not vim.api.nvim_buf_is_valid(entry.bufnr) then return end

  owner.active = entry
  set_win_buf_safely(vim.api.nvim_get_current_win(), entry.bufnr)
  render(entry)
  show_history_popup(owner, entry)
end

function M.select_history()
  local owner = owner_for_source(vim.api.nvim_get_current_buf())
  if not owner or #owner.results == 0 then
    notify("kulala_result_none")
    return
  end

  local items = {}
  for index, entry in ipairs(owner.results) do
    items[index] = {
      entry = entry,
      text = ("[%d] %s"):format(entry.counter, entry.title),
    }
  end
  vim.ui.select(items, {
    prompt = ("Kulala history — %s"):format(owner.source_label),
    format_item = function(item) return item.text end,
  }, function(choice)
    if choice then show_entry(choice.entry, true) end
  end)
end

local function remove_entry(entry)
  if not entry then return end
  entries_by_buf[entry.bufnr] = nil
  local owner = entry.owner
  for index, candidate in ipairs(owner.results) do
    if candidate == entry then
      table.remove(owner.results, index)
      break
    end
  end
  if owner.active == entry then owner.active = owner.results[#owner.results] end
  if #owner.results == 0 then owners[owner.key] = nil end
end

function M.delete_current()
  local entry = entries_by_buf[vim.api.nvim_get_current_buf()]
  if not entry then return end
  close_history_popup()
  local owner = entry.owner
  local index = select(1, history_position(entry))
  local next_entry = owner.results[index + 1] or owner.results[index - 1]
  local wins = vim.fn.win_findbuf(entry.bufnr)

  remove_entry(entry)
  for _, win in ipairs(wins) do
    if next_entry and vim.api.nvim_buf_is_valid(next_entry.bufnr) then
      set_win_buf_safely(win, next_entry.bufnr)
      render(next_entry)
    elseif vim.api.nvim_win_is_valid(win) then
      vim.wo[win].winfixbuf = false
      pcall(vim.api.nvim_win_close, win, false)
    end
  end
  if vim.api.nvim_buf_is_valid(entry.bufnr) then vim.api.nvim_buf_delete(entry.bufnr, { force = true }) end
  notify("kulala_result_deleted")
end

function M.clear_buffer_results(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end

  local entry = entries_by_buf[bufnr]
  local owner = entry and entry.owner or owner_for_source(bufnr)
  if not owner or #owner.results == 0 then
    notify("kulala_result_none")
    return
  end

  close_history_popup()

  local results_to_delete = {}
  for _, item in ipairs(owner.results) do
    table.insert(results_to_delete, item)
  end

  for _, item in ipairs(results_to_delete) do
    if item and item.bufnr then
      entries_by_buf[item.bufnr] = nil
      local wins = vim.fn.win_findbuf(item.bufnr)
      for _, win in ipairs(wins) do
        if vim.api.nvim_win_is_valid(win) then
          released_panes[win] = true
          vim.wo[win].winfixbuf = false
          pcall(vim.api.nvim_win_close, win, false)
        end
      end
      if vim.api.nvim_buf_is_valid(item.bufnr) then pcall(vim.api.nvim_buf_delete, item.bufnr, { force = true }) end
    end
  end

  owners[owner.key] = nil
  notify("kulala_result_deleted")
end

function M.close_current()
  local entry = entries_by_buf[vim.api.nvim_get_current_buf()]
  if not entry then return end
  close_history_popup()
  entry.owner.closed = true
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) then
    vim.wo[win].winfixbuf = false
    pcall(vim.api.nvim_win_close, win, false)
  end
end

function M.current_entry() return entries_by_buf[vim.api.nvim_get_current_buf()] end

function M.sync_source(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "http" and filetype ~= "rest" then return end
  active_source_key = source_key_for_buffer(bufnr)
  close_history_popup()

  local owner = owner_for_source(bufnr)
  local entry = owner and owner.active or nil
  if entry and not vim.api.nvim_buf_is_valid(entry.bufnr) then
    owner.active = owner.results[#owner.results]
    entry = owner.active
  end

  local win = result_window()
  if entry then
    if win then
      set_win_buf_safely(win, entry.bufnr)
      render(entry)
    elseif not owner.closed then
      show_entry(entry, false)
    end
  elseif win and vim.api.nvim_win_is_valid(win) then
    released_panes[win] = true
    vim.wo[win].winfixbuf = false
    pcall(vim.api.nvim_win_close, win, false)
  end
end

function M.ensure_editor_window()
  local result_buf = vim.api.nvim_get_current_buf()
  if vim.bo[result_buf].filetype ~= "kulala_result" then return vim.api.nvim_get_current_win() end
  protect_result_window(result_buf)

  local entry = entries_by_buf[result_buf]
  local source_buf = entry and entry.owner.source_buf or vim.b[result_buf].kulala_source_buf
  local source_path = entry and entry.owner.source_path or vim.b[result_buf].kulala_source_path
  if not source_buf or source_buf == 0 or not vim.api.nvim_buf_is_valid(source_buf) then
    if type(source_path) ~= "string" or source_path == "" then return nil end
    source_buf = vim.fn.bufadd(source_path)
    vim.fn.bufload(source_buf)
  end

  -- Prefer the result's existing source editor even if it accidentally inherited
  -- winfixbuf. Skipping it would create a duplicate source split.
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if
      win ~= vim.api.nvim_get_current_win()
      and vim.api.nvim_win_is_valid(win)
      and vim.api.nvim_win_get_buf(win) == source_buf
      and vim.api.nvim_win_get_config(win).relative == ""
    then
      vim.wo[win].winfixbuf = false
      vim.api.nvim_set_current_win(win)
      return win
    end
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if
      win ~= vim.api.nvim_get_current_win()
      and vim.api.nvim_win_is_valid(win)
      and not vim.wo[win].winfixbuf
      and vim.api.nvim_win_get_config(win).relative == ""
    then
      vim.api.nvim_set_current_win(win)
      return win
    end
  end

  local result_win = vim.api.nvim_get_current_win()
  local was_fixed = vim.wo[result_win].winfixbuf
  if was_fixed then vim.wo[result_win].winfixbuf = false end
  local opened, editor_win = pcall(vim.api.nvim_open_win, source_buf, true, {
    split = "left",
    win = result_win,
    noautocmd = true,
  })
  if vim.api.nvim_win_is_valid(result_win) then vim.wo[result_win].winfixbuf = was_fixed end
  if not opened or not editor_win or not vim.api.nvim_win_is_valid(editor_win) then return nil end
  vim.wo[editor_win].winfixbuf = false
  return editor_win
end

function M.rename_current()
  local entry = entries_by_buf[vim.api.nvim_get_current_buf()]
  if not entry then return end
  vim.ui.input({
    prompt = "Enter new result name: ",
    default = entry.title,
  }, function(input)
    input = input and vim.trim(input) or ""
    if input == "" or not vim.api.nvim_buf_is_valid(entry.bufnr) then return end
    entry.title = input
    vim.api.nvim_buf_set_name(entry.bufnr, result_uri(entry))
    render(entry)
    notify("kulala_result_renamed", input)
  end)
end

function M.jump_to_source()
  local entry = entries_by_buf[vim.api.nvim_get_current_buf()]
  if not entry then return end
  local owner = entry.owner
  local bufnr = owner.source_buf
  if (not bufnr or not vim.api.nvim_buf_is_valid(bufnr)) and owner.source_path ~= "" then
    bufnr = vim.fn.bufadd(owner.source_path)
    vim.fn.bufload(bufnr)
    owner.source_buf = bufnr
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end

  local win = vim.fn.win_findbuf(bufnr)[1]
  if win then
    vim.api.nvim_set_current_win(win)
  else
    local current_win = vim.api.nvim_get_current_win()
    released_panes[current_win] = true
    pane_buffers[current_win] = nil
    vim.wo[current_win].winfixbuf = false
    vim.api.nvim_win_set_buf(current_win, bufnr)
  end
  pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, tonumber(entry.response.line) or 1), 0 })
end

function M.setup()
  if registered then return end
  registered = true
  vim.treesitter.language.register("markdown", "kulala_result")

  upstream.on_after_request(function(data)
    local response = type(data) == "table" and data.response or nil
    if type(response) ~= "table" or seen_responses[response] then return end
    if response._kulala_cancelled then
      -- A cancelled kulala-core process can still emit a synthetic error
      -- response.  Do not turn it into a managed result pane.
      vim.schedule(close_upstream_ui)
      return
    end
    request_context.attach(response)
    seen_responses[response] = true
    vim.schedule(function()
      seen_responses[response] = nil
      M.capture(response)
    end)
  end)

  local group = vim.api.nvim_create_augroup("KulalaResultBuffers", { clear = true })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufUnload", "BufWipeout" }, {
    group = group,
    callback = function(args) remove_entry(entries_by_buf[args.buf]) end,
  })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    pattern = "*",
    callback = function(args)
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(args.buf) and vim.api.nvim_get_current_buf() == args.buf then
          M.sync_source(args.buf)
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
    group = group,
    callback = function(args) protect_result_window(args.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = group,
    callback = function(args) restore_result_pane(args.buf) end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      local win = tonumber(args.match)
      pane_buffers[win] = nil
      released_panes[win] = nil
    end,
  })
end

M._test = {
  owners = owners,
  entries_by_buf = entries_by_buf,
  render = render,
  show_entry = show_entry,
  close_history_popup = close_history_popup,
  protect_result_window = protect_result_window,
  pane_buffers = pane_buffers,
  released_panes = released_panes,
}

return M
