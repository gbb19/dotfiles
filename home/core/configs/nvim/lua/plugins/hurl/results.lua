-- lua/plugins/hurl/results.lua
-- Dedicated result pane, view switching, and history management for Hurl responses.

local M = {}

---@class HurlResultEntry
---@field bufnr integer
---@field counter integer
---@field title string
---@field raw_stdout string
---@field raw_stderr string
---@field exit_code integer
---@field duration_ms number
---@field view "all"|"body"|"headers"|"stats"
---@field source_buf integer
---@field source_path string
---@field source_line integer
---@field headers string[]
---@field body string[]
---@field stats string[]

---@class HurlResultOwner
---@field source_buf integer
---@field source_path string
---@field counter integer
---@field results HurlResultEntry[]
---@field active HurlResultEntry|nil
---@field win integer|nil

---@type table<string, HurlResultOwner>
local owners = {}
---@type table<integer, HurlResultEntry>
local entries_by_buf = {}
local pane_buffers = {}
local released_panes = {}

local function protect_result_window(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "hurl_result" then return end
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    if vim.api.nvim_win_is_valid(win) then
      released_panes[win] = nil
      pane_buffers[win] = bufnr
      vim.wo[win].winfixbuf = true
    end
  end
end

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Hurl Results" })
end

local function normalize(path)
  if not path or path == "" then return "" end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function owner_key(source_buf, source_path)
  if source_path and source_path ~= "" then
    return normalize(source_path)
  end
  return "buffer:" .. tostring(source_buf or 0)
end

---Ensures an unfixed editor window is focused when navigating from a locked result pane.
---Used by bufferline and Snacks pickers.
---@return integer|nil win
function M.ensure_editor_window()
  local result_buf = vim.api.nvim_get_current_buf()
  if vim.bo[result_buf].filetype ~= "hurl_result" then return vim.api.nvim_get_current_win() end
  protect_result_window(result_buf)

  local entry = entries_by_buf[result_buf]
  local source_buf = entry and entry.source_buf or vim.b[result_buf].hurl_source_buf
  local source_path = entry and entry.source_path or vim.b[result_buf].hurl_source_path
  if not source_buf or source_buf == 0 or not vim.api.nvim_buf_is_valid(source_buf) then
    if type(source_path) ~= "string" or source_path == "" then return nil end
    source_buf = vim.fn.bufadd(source_path)
    vim.fn.bufload(source_buf)
  end

  -- 1. Prefer the result's existing source editor window even if it was winfixbuf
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

  -- 2. Prefer any unfixed normal window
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

  -- 3. Open a split on the left of result_win and reset its winfixbuf
  local result_win = vim.api.nvim_get_current_win()
  local was_fixed = vim.wo[result_win].winfixbuf
  if was_fixed then vim.wo[result_win].winfixbuf = false end
  local opened, editor_win = pcall(vim.api.nvim_open_win, source_buf, true, {
    split = "left",
    win = result_win,
    noautocmd = true,
  })
  if vim.api.nvim_win_is_valid(result_win) then vim.wo[result_win].winfixbuf = true end
  if not opened or not editor_win or not vim.api.nvim_win_is_valid(editor_win) then return nil end
  vim.wo[editor_win].winfixbuf = false
  return editor_win
end

local function format_json_if_possible(raw_text)
  if not raw_text or raw_text == "" then return raw_text end
  local trimmed = vim.trim(raw_text)
  if not ((trimmed:sub(1, 1) == "{" and trimmed:sub(-1) == "}")
      or (trimmed:sub(1, 1) == "[" and trimmed:sub(-1) == "]"))
  then
    return raw_text
  end

  if vim.fn.executable("jq") == 1 then
    local out = vim.fn.system({ "jq", "." }, raw_text)
    if vim.v.shell_error == 0 and out and out ~= "" then
      return out
    end
  end

  return raw_text
end

---Apply syntax and Treesitter highlights to the result buffer.
---@param entry HurlResultEntry
---@param view "all"|"body"|"headers"|"stats"
local function apply_highlighting(entry, view)
  local bufnr = entry.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end

  -- Determine content type if present
  local content_type = ""
  for _, h in ipairs(entry.headers or {}) do
    local match = h:match("^[cC]ontent%-[tT]ype:%s*(.*)")
    if match then
      content_type = match:lower()
      break
    end
  end

  if view == "body" then
    -- In body-only view, enable native Tree-sitter parser if supported
    local lang = nil
    local raw = entry.raw_stdout or ""
    if content_type:match("json") or raw:match("^%s*[%[{]") then
      lang = "json"
    elseif content_type:match("html") or raw:match("^%s*<!DOCTYPE%s+html") or raw:match("^%s*<html") then
      lang = "html"
    elseif content_type:match("xml") or raw:match("^%s*<%?xml") then
      lang = "xml"
    end

    if lang then
      local ok = pcall(vim.treesitter.start, bufnr, lang)
      if ok then return end
    end
  end

  -- In "all", "headers", "stats", or fallback body: stop treesitter and apply syntax rules
  pcall(vim.treesitter.stop, bufnr)
  vim.api.nvim_buf_call(bufnr, function()
    vim.cmd([[
      syntax clear
      syntax match HurlSection "^=== .* ===$"
      syntax match HurlStatus2xx "^HTTP\/[12]\(\.[0-9]\)\? 2[0-9][0-9].*"
      syntax match HurlStatus3xx "^HTTP\/[12]\(\.[0-9]\)\? 3[0-9][0-9].*"
      syntax match HurlStatus4xx "^HTTP\/[12]\(\.[0-9]\)\? 4[0-9][0-9].*"
      syntax match HurlStatus5xx "^HTTP\/[12]\(\.[0-9]\)\? 5[0-9][0-9].*"
      syntax match HurlHeaderKey "^[a-zA-Z0-9_-]\+\ze:"
      syntax match HurlSummaryKey "^\(Status\|Duration\|Exit Code\)\s*\ze:"
      syntax match HurlJsonKey '"\zs[^"\r\n]\+\ze"\s*:'
      syntax match HurlKeyword "\<\(true\|false\|null\)\>"
      syntax match HurlNumber "\<[0-9]\+\(\.[0-9]\+\)\?\(ms\)\?\>"
      syntax match HurlString '"[^"\r\n]*"'

      highlight default link HurlSection Title
      highlight default link HurlStatus2xx DiagnosticOk
      highlight default link HurlStatus3xx DiagnosticInfo
      highlight default link HurlStatus4xx DiagnosticWarn
      highlight default link HurlStatus5xx DiagnosticError
      highlight default link HurlHeaderKey Keyword
      highlight default link HurlSummaryKey Special
      highlight default link HurlJsonKey Identifier
      highlight default link HurlKeyword Boolean
      highlight default link HurlNumber Number
      highlight default link HurlString String
    ]])
  end)
end

---Parse raw hurl output into headers, body, and stats sections.
---@param stdout string
---@param stderr string
---@param exit_code integer
---@param duration_ms number
---@return { headers: string[], body: string[], stats: string[] }
local function parse_output(stdout, stderr, exit_code, duration_ms)
  local headers = {}
  local body = {}
  local stats = {}

  local formatted_stdout = format_json_if_possible(stdout)
  local stdout_lines = vim.split(formatted_stdout or "", "\n", { plain = true })
  if #stdout_lines > 1 and stdout_lines[#stdout_lines] == "" then
    table.remove(stdout_lines, #stdout_lines)
  end
  local stderr_lines = vim.split(stderr or "", "\n", { plain = true })

  -- Check if stderr has HTTP response headers (when run with -v/--verbose)
  for _, line in ipairs(stderr_lines) do
    if line:match("^< HTTP/") or line:match("^< ") then
      headers[#headers + 1] = line:gsub("^< ", "")
    elseif line:match("^[*>]") then
      -- Curl/Hurl request trace
    elseif vim.trim(line) ~= "" then
      stats[#stats + 1] = line
    end
  end

  body = stdout_lines

  local status_line = headers[1] or ((exit_code or 0) == 0 and "HTTP Execution Success" or "HTTP Execution Failed")
  table.insert(stats, 1, ("Duration : %.1f ms"):format(duration_ms or 0))
  table.insert(stats, 1, ("Status   : %s (Exit Code: %d)"):format(status_line, exit_code or 0))

  return {
    headers = headers,
    body = body,
    stats = stats,
  }
end

---Render the chosen view into the entry's buffer.
---@param entry HurlResultEntry
---@param view "all"|"body"|"headers"|"stats"
local function render(entry, view)
  if not entry or not vim.api.nvim_buf_is_valid(entry.bufnr) then return end
  entry.view = view

  local lines = {}
  if view == "body" then
    lines = entry.body
  elseif view == "headers" then
    lines = #entry.headers > 0 and entry.headers or { "(No headers captured; run with verbose enabled)" }
  elseif view == "stats" then
    lines = entry.stats
  else -- "all"
    if #entry.headers > 0 then
      lines[#lines + 1] = "=== Response Headers ==="
      vim.list_extend(lines, entry.headers)
      lines[#lines + 1] = ""
    end
    lines[#lines + 1] = "=== Response Body ==="
    vim.list_extend(lines, entry.body)
    if #entry.stats > 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "=== Execution Summary ==="
      vim.list_extend(lines, entry.stats)
    end
  end

  vim.bo[entry.bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(entry.bufnr, 0, -1, false, lines)
  vim.bo[entry.bufnr].modifiable = false
  apply_highlighting(entry, view)
end

---Setup keymaps and buffer options for a result buffer.
---@param entry HurlResultEntry
local function setup_result_buffer(entry)
  local bufnr = entry.bufnr
  local opts = { buf = bufnr, silent = true }

  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].filetype = "hurl_result"

  vim.b[bufnr].hurl_source_buf = entry.source_buf
  vim.b[bufnr].hurl_source_path = entry.source_path

  -- Navigation and view switching
  vim.keymap.set("n", "B", function() render(entry, "body") end, vim.tbl_extend("force", opts, { desc = "Hurl: View Body" }))
  vim.keymap.set("n", "H", function() render(entry, "headers") end, vim.tbl_extend("force", opts, { desc = "Hurl: View Headers" }))
  vim.keymap.set("n", "A", function() render(entry, "all") end, vim.tbl_extend("force", opts, { desc = "Hurl: View All" }))
  vim.keymap.set("n", "S", function() render(entry, "stats") end, vim.tbl_extend("force", opts, { desc = "Hurl: View Stats" }))
  vim.keymap.set("n", "[b", function() M.cycle(entry.source_buf, -1) end, vim.tbl_extend("force", opts, { desc = "Hurl: Previous Result" }))
  vim.keymap.set("n", "]b", function() M.cycle(entry.source_buf, 1) end, vim.tbl_extend("force", opts, { desc = "Hurl: Next Result" }))
  vim.keymap.set("n", "q", function() M.close_window(entry.source_buf) end, vim.tbl_extend("force", opts, { desc = "Hurl: Close Result Window" }))
  vim.keymap.set("n", "<CR>", function() M.jump_to_source(entry) end, vim.tbl_extend("force", opts, { desc = "Hurl: Jump to Source" }))
  vim.keymap.set("n", "<leader>bd", function() M.delete_entry(entry) end, vim.tbl_extend("force", opts, { desc = "Hurl: Delete Result" }))
  vim.keymap.set("n", "<leader>hx", function() M.clear_results(entry.source_buf) end, vim.tbl_extend("force", opts, { desc = "Hurl: Clear Results" }))
end

---Open or focus the result window for a given entry.
---@param entry HurlResultEntry
---@param focus? boolean
local function open_window(entry, focus)
  local key = owner_key(entry.source_buf, entry.source_path)
  local owner = owners[key]
  if not owner then return end

  local win = owner.win
  if not win or not vim.api.nvim_win_is_valid(win) then
    -- Find an existing split on the right or create one
    local original_win = vim.api.nvim_get_current_win()
    vim.cmd("botright vsplit")
    win = vim.api.nvim_get_current_win()
    owner.win = win
    if not focus then
      vim.api.nvim_set_current_win(original_win)
    end
  end

  local was_fixed = vim.wo[win].winfixbuf
  if was_fixed then vim.wo[win].winfixbuf = false end
  vim.api.nvim_win_set_buf(win, entry.bufnr)
  released_panes[win] = nil
  pane_buffers[win] = entry.bufnr
  vim.wo[win].winfixbuf = true
  vim.wo[win].wrap = false
  render(entry, entry.view or "all")
end

local function restore_result_pane(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "hurl_result" then return end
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
        if vim.api.nvim_buf_is_valid(current) and vim.bo[current].filetype == "hurl_result" then return end

        vim.wo[win].winfixbuf = false
        local restored = pcall(vim.api.nvim_win_set_buf, win, expected)
        if vim.api.nvim_win_is_valid(win) then vim.wo[win].winfixbuf = true end
        if restored and entries_by_buf[expected] then render(entries_by_buf[expected]) end
      end)
    end
  end
end

---Save and display execution result.
---@param opts { source_buf: integer, source_path: string, source_line: integer, stdout: string, stderr: string, exit_code: integer, duration_ms: number, title?: string }
---@return HurlResultEntry
function M.display(opts)
  local key = owner_key(opts.source_buf, opts.source_path)
  local owner = owners[key]
  if not owner then
    owner = {
      source_buf = opts.source_buf,
      source_path = opts.source_path,
      counter = 0,
      results = {},
      active = nil,
      win = nil,
    }
    owners[key] = owner
  end

  owner.counter = owner.counter + 1
  local slug = opts.source_path ~= "" and vim.fs.basename(opts.source_path) or ("buf-" .. opts.source_buf)
  local title = opts.title or ("Run #" .. owner.counter)
  local buf_name = ("hurl-result://%s/%03d"):format(slug, owner.counter)

  local bufnr = vim.api.nvim_create_buf(false, true)
  pcall(vim.api.nvim_buf_set_name, bufnr, buf_name)

  local parsed = parse_output(opts.stdout, opts.stderr, opts.exit_code, opts.duration_ms)

  ---@type HurlResultEntry
  local entry = {
    bufnr = bufnr,
    counter = owner.counter,
    title = title,
    raw_stdout = opts.stdout or "",
    raw_stderr = opts.stderr or "",
    exit_code = opts.exit_code or 0,
    duration_ms = opts.duration_ms or 0,
    view = "all",
    source_buf = opts.source_buf,
    source_path = opts.source_path,
    source_line = opts.source_line or 1,
    headers = parsed.headers,
    body = parsed.body,
    stats = parsed.stats,
  }

  owner.results[#owner.results + 1] = entry
  owner.active = entry
  entries_by_buf[bufnr] = entry

  local max_history = vim.g.HurlMaxResultsHistory or 25
  while #owner.results > max_history do
    local oldest = table.remove(owner.results, 1)
    if oldest and oldest.bufnr and vim.api.nvim_buf_is_valid(oldest.bufnr) then
      entries_by_buf[oldest.bufnr] = nil
      pcall(vim.api.nvim_buf_delete, oldest.bufnr, { force = true })
    end
  end

  setup_result_buffer(entry)
  open_window(entry, false)
  return entry
end

---Cycle result history for a source buffer.
---@param source_buf integer
---@param direction integer 1 for next, -1 for prev
function M.cycle(source_buf, direction)
  local path = vim.api.nvim_buf_get_name(source_buf)
  local key = owner_key(source_buf, path)
  local owner = owners[key]
  if not owner or #owner.results == 0 then
    notify("hurl_result_none")
    return
  end

  local current_idx = 1
  for idx, entry in ipairs(owner.results) do
    if entry == owner.active then
      current_idx = idx
      break
    end
  end

  local next_idx = current_idx + direction
  if next_idx < 1 then
    next_idx = #owner.results
  elseif next_idx > #owner.results then
    next_idx = 1
  end

  owner.active = owner.results[next_idx]
  open_window(owner.active, false)
  notify("hurl_result_active", ("Result %d/%d · %s"):format(next_idx, #owner.results, owner.active.title))
end

---Jump from result buffer back to source file and line.
---@param entry HurlResultEntry
function M.jump_to_source(entry)
  if not entry then return end
  local target_win = M.ensure_editor_window()
  if not target_win then return end

  if vim.api.nvim_buf_is_valid(entry.source_buf) then
    vim.api.nvim_set_current_win(target_win)
    vim.api.nvim_set_current_buf(entry.source_buf)
    if entry.source_line and entry.source_line > 0 then
      pcall(vim.api.nvim_win_set_cursor, target_win, { entry.source_line, 0 })
    end
  elseif entry.source_path ~= "" and vim.fn.filereadable(entry.source_path) == 1 then
    vim.api.nvim_set_current_win(target_win)
    vim.cmd("edit " .. vim.fn.fnameescape(entry.source_path))
    if entry.source_line and entry.source_line > 0 then
      pcall(vim.api.nvim_win_set_cursor, target_win, { entry.source_line, 0 })
    end
  end
end

---Close result window.
---@param source_buf integer
function M.close_window(source_buf)
  local path = vim.api.nvim_buf_get_name(source_buf)
  local key = owner_key(source_buf, path)
  local owner = owners[key]
  if owner and owner.win and vim.api.nvim_win_is_valid(owner.win) then
    released_panes[owner.win] = true
    pane_buffers[owner.win] = nil
    vim.wo[owner.win].winfixbuf = false
    pcall(vim.api.nvim_win_close, owner.win, true)
    owner.win = nil
  end
end

---Delete entry from history.
---@param entry HurlResultEntry
function M.delete_entry(entry)
  if not entry then return end
  local key = owner_key(entry.source_buf, entry.source_path)
  local owner = owners[key]
  if not owner then return end

  for idx, item in ipairs(owner.results) do
    if item == entry then
      table.remove(owner.results, idx)
      entries_by_buf[entry.bufnr] = nil
      pcall(vim.api.nvim_buf_delete, entry.bufnr, { force = true })
      notify("hurl_result_deleted")
      if #owner.results > 0 then
        local next_idx = math.min(idx, #owner.results)
        owner.active = owner.results[next_idx]
        open_window(owner.active, false)
      else
        owner.active = nil
        M.close_window(entry.source_buf)
      end
      return
    end
  end
end

---Clear all results for a buffer.
---@param source_buf integer
function M.clear_results(source_buf)
  local path = vim.api.nvim_buf_get_name(source_buf)
  local key = owner_key(source_buf, path)
  local owner = owners[key]
  if not owner then return end

  for _, entry in ipairs(owner.results) do
    entries_by_buf[entry.bufnr] = nil
    if vim.api.nvim_buf_is_valid(entry.bufnr) then
      pcall(vim.api.nvim_buf_delete, entry.bufnr, { force = true })
    end
  end
  owner.results = {}
  owner.active = nil
  M.close_window(source_buf)
  notify("hurl_result_deleted", "Cleared all results")
end

---Open latest result for current buffer.
---@param source_buf? integer
function M.open_latest(source_buf)
  source_buf = source_buf or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(source_buf)
  local key = owner_key(source_buf, path)
  local owner = owners[key]
  if not owner or not owner.active then
    notify("hurl_result_none")
    return
  end
  open_window(owner.active, true)
end

---Select result from history via picker.
---@param source_buf? integer
function M.select_history(source_buf)
  source_buf = source_buf or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(source_buf)
  local key = owner_key(source_buf, path)
  local owner = owners[key]
  if not owner or #owner.results == 0 then
    notify("hurl_result_none")
    return
  end

  vim.ui.select(owner.results, {
    prompt = "Hurl Response History:",
    format_item = function(item)
      local status = item.exit_code == 0 and "PASS" or "FAIL"
      return ("#%03d [%s] %-25s (%.1fms)"):format(item.counter, status, item.title, item.duration_ms)
    end,
  }, function(choice)
    if choice then
      owner.active = choice
      open_window(choice, true)
    end
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("HurlResultBuffers", { clear = true })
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
      if win then
        pane_buffers[win] = nil
        released_panes[win] = nil
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      local buf = args.buf
      if vim.bo[buf].filetype == "hurl" then
        M.clear_results(buf)
        local path = vim.api.nvim_buf_get_name(buf)
        local key = owner_key(buf, path)
        owners[key] = nil
      end
    end,
  })
end

M._test = {
  owners = owners,
  entries_by_buf = entries_by_buf,
  protect_result_window = protect_result_window,
  pane_buffers = pane_buffers,
  released_panes = released_panes,
}

return M
