-- Persistent, private response examples keyed by project, source, and request.

local M = {}
local request_context = require("plugins.kulala.request_context")
local upstream = require("plugins.kulala.upstream")

local SCHEMA_VERSION = 1
local registered = false
local armed = {}
local pending = {}
local storage_root_override

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Kulala Examples" })
end

local function normalize(path)
  if type(path) ~= "string" or path == "" then return "" end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function safe_label(value, fallback)
  value = vim.trim(tostring(value or ""))
  return value ~= "" and value or fallback
end

local function segment(value, fallback)
  value = safe_label(value, fallback)
  local readable = value:lower():gsub("[^%w%s_-]", ""):gsub("[%s_]+", "-"):gsub("-+", "-")
  readable = readable:gsub("^%-+", ""):gsub("%-+$", ""):sub(1, 48)
  if readable == "" then readable = fallback end
  return ("%s-%s"):format(readable, vim.fn.sha256(value):sub(1, 10))
end

local function storage_root()
  return storage_root_override or vim.fs.joinpath(vim.fn.stdpath("data"), "kulala", "examples")
end

local function project_root(bufnr)
  return require("plugins.kulala.environment").project_root(bufnr)
end

local function project_bucket(root)
  local label = vim.fn.fnamemodify(root, ":t")
  return vim.fs.joinpath(storage_root(), segment(root, safe_label(label, "project")))
end

local function relative_source(root, path)
  root, path = normalize(root), normalize(path)
  local prefix = root ~= "" and (root .. "/") or ""
  if prefix ~= "" and path:sub(1, #prefix) == prefix then return path:sub(#prefix + 1) end
  return vim.fn.fnamemodify(path, ":t")
end

local function locator(root, source_path, request_name, example_name)
  local source = relative_source(root, source_path)
  local directory = vim.fs.joinpath(
    project_bucket(root),
    segment(source, "source"),
    segment(request_name, "request"),
    segment(example_name, "example")
  )
  return {
    directory = directory,
    metadata = vim.fs.joinpath(directory, "metadata.json"),
    project_root = root,
    source = source,
  }
end

local function request_block(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local win = vim.fn.bufwinid(bufnr)
  local cursor = win ~= -1 and vim.api.nvim_win_get_cursor(win)[1] or 1
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor, false)
  for index = #lines, 1, -1 do
    local name = lines[index]:match("^%s*###%s*(.-)%s*$")
    if name then
      name = vim.trim(name)
      return {
        line = index,
        name = name ~= "" and name or nil,
      }
    end
  end
end

local function ensure_directory(path)
  if vim.fn.isdirectory(path) == 0 then
    local ok = vim.fn.mkdir(path, "p", 448)
    if ok == 0 and vim.fn.isdirectory(path) == 0 then return false, "could not create " .. path end
  end
  pcall(vim.uv.fs_chmod, path, 448)
  return true
end

local function atomic_write(path, contents)
  local directory = vim.fs.dirname(path)
  local ok, error = ensure_directory(directory)
  if not ok then return false, error end

  local temporary = ("%s.tmp-%d-%s"):format(path, vim.fn.getpid(), tostring(vim.uv.hrtime()))
  local fd, open_error = vim.uv.fs_open(temporary, "w", 384)
  if not fd then return false, open_error end

  local written, write_error = vim.uv.fs_write(fd, contents, -1)
  if written == #contents then pcall(vim.uv.fs_fsync, fd) end
  vim.uv.fs_close(fd)
  if written ~= #contents then
    pcall(vim.uv.fs_unlink, temporary)
    return false, write_error or "incomplete write"
  end

  local renamed, rename_error = vim.uv.fs_rename(temporary, path)
  if not renamed then
    pcall(vim.uv.fs_unlink, temporary)
    return false, rename_error
  end
  pcall(vim.uv.fs_chmod, path, 384)
  return true
end

local function decode_json(contents)
  local ok, value = pcall(vim.json.decode, contents)
  return ok and value or nil
end

local function read_file(path)
  local fd = vim.uv.fs_open(path, "r", 384)
  if not fd then return nil end
  local stat = vim.uv.fs_fstat(fd)
  local contents = stat and vim.uv.fs_read(fd, stat.size, 0) or nil
  vim.uv.fs_close(fd)
  return contents
end

local function content_type(response)
  for key, value in pairs(type(response.headers_tbl) == "table" and response.headers_tbl or {}) do
    if tostring(key):lower() == "content-type" then
      if type(value) == "table" then value = value[1] end
      return tostring(value or "")
    end
  end
  return ""
end

local function response_body_file(response)
  local body = tostring(response.body or "")
  local json = body ~= "" and pcall(vim.json.decode, body)
  return json and "response.json" or "response.txt", body
end

local function save(arm, response)
  local code = tonumber(response.response_code) or tonumber(response.code) or 0
  if code <= 0 then
    notify("kulala_example_no_response")
    return nil
  end

  local body_file, body = response_body_file(response)
  local old_metadata = decode_json(read_file(arm.location.metadata) or "")
  local metadata = {
    version = SCHEMA_VERSION,
    name = arm.name,
    project_root = arm.location.project_root,
    source = arm.location.source,
    request_name = arm.request_name,
    request_line = arm.request_line,
    environment = arm.environment,
    method = safe_label(response.method, arm.method):upper(),
    status = code,
    content_type = content_type(response),
    saved_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    body_file = body_file,
  }

  local body_path = vim.fs.joinpath(arm.location.directory, body_file)
  local body_ok, body_error = atomic_write(body_path, body)
  if not body_ok then
    notify("kulala_example_save_failed", tostring(body_error))
    return nil
  end

  local metadata_ok, metadata_error = atomic_write(arm.location.metadata, vim.json.encode(metadata))
  if not metadata_ok then
    notify("kulala_example_save_failed", tostring(metadata_error))
    return nil
  end

  if
    type(old_metadata) == "table"
    and type(old_metadata.body_file) == "string"
    and old_metadata.body_file ~= body_file
  then
    pcall(vim.uv.fs_unlink, vim.fs.joinpath(arm.location.directory, old_metadata.body_file))
  end

  notify("kulala_example_saved", ("%s · %s"):format(arm.request_name, arm.name))
  return metadata
end

local function load_item(metadata_path)
  local metadata = decode_json(read_file(metadata_path) or "")
  if type(metadata) ~= "table" or metadata.version ~= SCHEMA_VERSION then return nil end
  if type(metadata.body_file) ~= "string" or metadata.body_file == "" then return nil end

  local body_path = vim.fs.joinpath(vim.fs.dirname(metadata_path), metadata.body_file)
  local body = read_file(body_path)
  if body == nil then return nil end
  return {
    metadata = metadata,
    metadata_path = metadata_path,
    body_path = body_path,
    body = body,
    text = table.concat({
      tostring(metadata.name or ""),
      tostring(metadata.request_name or ""),
      tostring(metadata.source or ""),
      tostring(metadata.environment or ""),
      tostring(metadata.status or ""),
    }, " "),
  }
end

function M.list(root)
  root = normalize(root)
  if root == "" then return {} end

  local bucket = project_bucket(root)
  if vim.fn.isdirectory(bucket) == 0 then return {} end
  local items = {}
  for _, path in ipairs(vim.fn.globpath(bucket, "**/metadata.json", false, true)) do
    local item = load_item(path)
    if item and normalize(item.metadata.project_root) == root then items[#items + 1] = item end
  end
  table.sort(items, function(a, b)
    return tostring(a.metadata.saved_at or "") > tostring(b.metadata.saved_at or "")
  end)
  return items
end

local function remove_arm(arm)
  for index, candidate in ipairs(armed) do
    if candidate == arm then
      table.remove(armed, index)
      if arm.timer and not arm.timer:is_closing() then
        arm.timer:stop()
        arm.timer:close()
      end
      arm.timer = nil
      return true
    end
  end
  return false
end

function M.bind(context, request)
  if not context or not context.identity then return end

  local identity = context.identity
  local arm
  for _, candidate in ipairs(armed) do
    local same_source = identity.source_buf == candidate.source_buf
      or (normalize(identity.source_path) ~= "" and normalize(identity.source_path) == candidate.source_path)
    local same_request = identity.name == "" or identity.name == candidate.request_name
    if same_source and same_request then
      arm = candidate
      break
    end
  end
  if not arm then return end

  remove_arm(arm)
  arm.bound = true
  arm.method = safe_label(identity.method, "HTTP")
  arm.environment = require("plugins.kulala.environment").get(arm.source_buf)
  pending[context.id] = arm
end

function M.capture(response)
  if type(response) ~= "table" then return nil end
  local context = request_context.attach(response)
  local id = response._kulala_context_id or (context and context.id)
  local arm = id and pending[id] or nil
  if not arm then return nil end
  pending[id] = nil
  return save(arm, response)
end

local function begin_run(arm)
  require("plugins.kulala.environment").with_active(arm.source_buf, function()
    armed[#armed + 1] = arm
    local timeout = tonumber((upstream.config().kulala_core or {}).timeout) or 60000
    arm.timer = vim.defer_fn(function()
      if remove_arm(arm) then
        notify("kulala_example_run_failed", "Kulala did not start the named request before timeout")
      end
    end, math.max(timeout * 2, 15000))

    local ok, error = pcall(function() require("kulala").run() end)
    if not ok then
      remove_arm(arm)
      notify("kulala_example_run_failed", tostring(error))
    end
  end)
end

function M.run_and_save(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local block = request_block(bufnr)
  if not block or not block.name then
    notify("kulala_example_request_unnamed")
    return
  end

  local source_path = normalize(vim.api.nvim_buf_get_name(bufnr))
  local root = project_root(bufnr)
  if source_path == "" or not root then
    notify("kulala_example_save_failed", "request buffer has no project path")
    return
  end

  vim.ui.input({
    prompt = ("Example name for %s: "):format(block.name),
  }, function(input)
    local name = vim.trim(input or "")
    if name == "" then return end
    local arm = {
      name = name,
      request_name = block.name,
      request_line = block.line,
      source_buf = bufnr,
      source_path = source_path,
      location = locator(root, source_path, block.name, name),
      bound = false,
    }

    if vim.uv.fs_stat(arm.location.metadata) then
      vim.ui.select({ "Overwrite", "Cancel" }, {
        prompt = ("Example '%s' already exists"):format(name),
      }, function(choice)
        if choice == "Overwrite" then begin_run(arm) end
      end)
    else
      begin_run(arm)
    end
  end)
end

local function preview(ctx)
  if not ctx.item or not vim.api.nvim_buf_is_valid(ctx.buf) then return end
  local metadata = ctx.item.metadata
  local language = metadata.body_file == "response.json" and "json" or "text"
  local lines = {
    ("# %s"):format(metadata.name),
    "",
    ("- Request: `%s`"):format(metadata.request_name),
    ("- Source: `%s:%s`"):format(metadata.source, metadata.request_line or 1),
    ("- Status: `%s`"):format(metadata.status),
    ("- Environment: `%s`"):format(metadata.environment or "none"),
    ("- Saved: `%s`"):format(metadata.saved_at or ""),
    "",
    ("```%s"):format(language),
  }
  vim.list_extend(lines, vim.split(ctx.item.body, "\n", { plain = true }))
  lines[#lines + 1] = "```"
  vim.bo[ctx.buf].modifiable = true
  vim.api.nvim_buf_set_lines(ctx.buf, 0, -1, false, lines)
  vim.bo[ctx.buf].filetype = "markdown"
  vim.bo[ctx.buf].modifiable = false
end

local function restore_source(viewer)
  if not vim.api.nvim_buf_is_valid(viewer) then return end
  local source_buf = vim.b[viewer].kulala_source_buf
  local line = tonumber(vim.b[viewer].kulala_source_line) or 1
  local win = vim.fn.bufwinid(viewer)
  if
    win ~= -1
    and source_buf
    and vim.api.nvim_buf_is_valid(source_buf)
    and vim.api.nvim_win_is_valid(win)
  then
    vim.api.nvim_win_set_buf(win, source_buf)
    pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, line), 0 })
  end
  if vim.api.nvim_buf_is_valid(viewer) then vim.api.nvim_buf_delete(viewer, { force = true }) end
end

function M.open_example(item, source_buf, source_win)
  if not item or type(item.body) ~= "string" then return nil end
  source_buf = source_buf or vim.api.nvim_get_current_buf()
  if not source_win or not vim.api.nvim_win_is_valid(source_win) then
    source_win = vim.fn.bufwinid(source_buf)
  end
  if source_win == -1 or not vim.api.nvim_win_is_valid(source_win) then
    require("core.layout").jump_to_normal_window()
    local candidate = vim.api.nvim_get_current_win()
    if
      vim.api.nvim_win_is_valid(candidate)
      and vim.api.nvim_win_get_config(candidate).relative == ""
      and not vim.wo[candidate].winfixbuf
    then
      source_win = candidate
    end
  end
  if not source_win or not vim.api.nvim_win_is_valid(source_win) then return nil end

  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(
    bufnr,
    ("kulala-example://%s/%s-%d"):format(
      segment(item.metadata.request_name, "request"),
      segment(item.metadata.name, "example"),
      bufnr
    )
  )
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(item.body, "\n", { plain = true }))
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].buflisted = false
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].filetype = "kulala_example"
  vim.bo[bufnr].syntax = item.metadata.body_file == "response.json" and "json" or "text"
  vim.bo[bufnr].modified = false
  vim.bo[bufnr].modifiable = false
  vim.bo[bufnr].readonly = true
  vim.b[bufnr].kulala_source_buf = source_buf
  vim.b[bufnr].kulala_source_line = tonumber(item.metadata.request_line) or 1
  vim.keymap.set("n", "q", function() restore_source(bufnr) end,
    { buffer = bufnr, silent = true, desc = "Kulala: Close Example" })
  vim.keymap.set("n", "<CR>", function() restore_source(bufnr) end,
    { buffer = bufnr, silent = true, desc = "Kulala: Jump to Example Request" })

  vim.api.nvim_win_set_buf(source_win, bufnr)
  vim.api.nvim_set_current_win(source_win)
  pcall(vim.treesitter.start, bufnr, item.metadata.body_file == "response.json" and "json" or nil)
  return bufnr
end

function M.browse(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype == "kulala_result" then
    bufnr = tonumber(vim.b[bufnr].kulala_source_buf) or bufnr
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local root = project_root(bufnr)
  local items = root and M.list(root) or {}
  if #items == 0 then
    notify("kulala_example_none")
    return
  end

  local block = request_block(bufnr)
  if block and block.name then
    table.sort(items, function(a, b)
      local a_current = a.metadata.request_name == block.name
      local b_current = b.metadata.request_name == block.name
      if a_current ~= b_current then return a_current end
      return tostring(a.metadata.saved_at or "") > tostring(b.metadata.saved_at or "")
    end)
  end

  local source_win = vim.fn.bufwinid(bufnr)
  require("snacks").picker({
    title = "Kulala Examples",
    items = items,
    format = function(item)
      return {
        { tostring(item.metadata.name), "Normal" },
        { ("  %s"):format(item.metadata.request_name), "Comment" },
        { ("  %s"):format(item.metadata.status), "DiagnosticInfo" },
        { ("  [%s]"):format(item.metadata.environment or "none"), "Special" },
      }
    end,
    preview = preview,
    confirm = function(picker, item)
      picker:close()
      if not item then return end
      vim.schedule(function() M.open_example(item, bufnr, source_win) end)
    end,
  })
end

function M.setup()
  if registered then return end
  registered = true
  upstream.on_after_request(function(data)
    local response = type(data) == "table" and data.response or nil
    if response then M.capture(response) end
  end)
end

M._test = {
  armed = armed,
  atomic_write = atomic_write,
  locator = locator,
  load_item = load_item,
  pending = pending,
  preview = preview,
  request_block = request_block,
  reset = function()
    while #armed > 0 do remove_arm(armed[1]) end
    for id in pairs(pending) do pending[id] = nil end
  end,
  set_storage_root = function(path) storage_root_override = path end,
}

return M
