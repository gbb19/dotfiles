-- Persistent response examples stored beside the project request collection.

local M = {}
local request_context = require("plugins.kulala.request_context")
local upstream = require("plugins.kulala.upstream")

local SCHEMA_VERSION = 1
local registered = false
local armed = {}
local pending = {}
local storage_root_override
local indicator_namespace = vim.api.nvim_create_namespace("kulala_examples")
local refresh_project

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Kulala Examples" }) end

local function normalize(path)
  if type(path) ~= "string" or path == "" then return "" end
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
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

local function path_component(value, fallback)
  value = vim.trim(tostring(value or ""))
  value = value:gsub("[/\\%z]", "-"):gsub("%.%.", "-"):gsub("%s+", "-")
  value = value:gsub("^%.*$", "")
  return value ~= "" and value or fallback
end

local function storage_root(root) return storage_root_override or vim.fs.joinpath(root, ".kulala", "examples") end

local function project_root(bufnr) return require("plugins.kulala.environment").project_root(bufnr) end

local function project_bucket(root) return storage_root(root) end

local function relative_source(root, path)
  root, path = normalize(root), normalize(path)
  local prefix = root ~= "" and (root .. "/") or ""
  if prefix ~= "" and path:sub(1, #prefix) == prefix then return path:sub(#prefix + 1) end
  return vim.fn.fnamemodify(path, ":t")
end

local function locator(root, source_path, request_name, example_name)
  root = normalize(root)
  local source = relative_source(root, source_path)
  local source_parts = {}
  for part in source:gmatch("[^/]+") do
    source_parts[#source_parts + 1] = path_component(part, "source")
  end
  local path_parts = { project_bucket(root) }
  vim.list_extend(path_parts, source_parts)
  path_parts[#path_parts + 1] = path_component(request_name, "request")
  path_parts[#path_parts + 1] = path_component(example_name, "example")
  local directory = vim.fs.joinpath(unpack(path_parts))
  return {
    directory = directory,
    metadata = vim.fs.joinpath(directory, "metadata.json"),
    project_root = root,
    source = source,
  }
end

local function request_block(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local current_win = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_win_get_buf(current_win) == bufnr and current_win or vim.fn.bufwinid(bufnr)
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
  if refresh_project then refresh_project(metadata.project_root) end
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
  table.sort(items, function(a, b) return tostring(a.metadata.saved_at or "") > tostring(b.metadata.saved_at or "") end)
  return items
end

local function metadata_for_source(root, source)
  local requests = {}
  local bucket = project_bucket(root)
  if vim.fn.isdirectory(bucket) == 0 then return requests end

  for _, path in ipairs(vim.fn.globpath(bucket, "**/metadata.json", false, true)) do
    local metadata = decode_json(read_file(path) or "")
    if
      type(metadata) == "table"
      and metadata.version == SCHEMA_VERSION
      and normalize(metadata.project_root) == root
      and vim.fs.normalize(tostring(metadata.source or "")) == source
      and type(metadata.body_file) == "string"
      and vim.uv.fs_stat(vim.fs.joinpath(vim.fs.dirname(path), metadata.body_file)) ~= nil
    then
      local request_name = vim.trim(tostring(metadata.request_name or ""))
      local example_name = vim.trim(tostring(metadata.name or ""))
      if request_name ~= "" and example_name ~= "" then
        requests[request_name] = requests[request_name] or {}
        requests[request_name][#requests[request_name] + 1] = example_name
      end
    end
  end

  for _, names in pairs(requests) do
    table.sort(names)
  end
  return requests
end

---@param bufnr? integer
function M.refresh(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  vim.api.nvim_buf_clear_namespace(bufnr, indicator_namespace, 0, -1)
  local filetype = vim.bo[bufnr].filetype
  if (filetype ~= "http" and filetype ~= "rest") or vim.b[bufnr].kulala_synthetic then return end

  local root = normalize(project_root(bufnr))
  local source_path = normalize(vim.api.nvim_buf_get_name(bufnr))
  if root == "" or source_path == "" then return end

  local source = vim.fs.normalize(relative_source(root, source_path))
  local requests = metadata_for_source(root, source)

  for index, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    local request_name = vim.trim(line:match("^%s*###%s*(.-)%s*$") or "")
    local names = request_name ~= "" and requests[request_name] or nil
    if names and #names > 0 then
      vim.api.nvim_buf_set_extmark(bufnr, indicator_namespace, index - 1, 0, {
        virt_text = { { ("  Examples: %d"):format(#names), "DiagnosticInfo" } },
        virt_text_pos = "eol",
        priority = 80,
      })
    end
  end
end

refresh_project = function(root)
  root = normalize(root)
  if root == "" then return end
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if
      vim.api.nvim_buf_is_valid(bufnr)
      and (vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest")
      and normalize(project_root(bufnr)) == root
    then
      M.refresh(bufnr)
    end
  end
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
  local root = normalize(project_root(bufnr))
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

local function source_from_response(response, source_buf)
  source_buf = source_buf or tonumber(response._kulala_source_buf)
  if source_buf == 0 or (source_buf and not vim.api.nvim_buf_is_valid(source_buf)) then source_buf = nil end
  local source_path = normalize(response._kulala_source_path)
  if source_path == "" and source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    source_path = normalize(vim.api.nvim_buf_get_name(source_buf))
  end
  if source_path == "" then source_path = normalize(response.file or response.buf_name) end
  if not source_buf and source_path ~= "" then
    local candidate = vim.fn.bufnr(source_path)
    if candidate >= 0 and vim.api.nvim_buf_is_valid(candidate) then source_buf = candidate end
  end
  return source_buf, source_path
end

local function prompt_save_response(response, source_buf, request_name)
  local source_path
  source_buf, source_path = source_from_response(response, source_buf)
  local root = source_buf and normalize(project_root(source_buf)) or nil
  if not root or source_path == "" or request_name == "" then
    notify("kulala_example_save_failed", "response has no named source request")
    return
  end

  vim.ui.input({ prompt = ("Example name for %s: "):format(request_name) }, function(input)
    local name = vim.trim(input or "")
    if name == "" then return end
    local arm = {
      name = name,
      request_name = request_name,
      request_line = tonumber(response.line) or 1,
      source_buf = source_buf,
      source_path = source_path,
      environment = require("plugins.kulala.environment").get(source_buf),
      method = response.method,
      location = locator(root, source_path, request_name, name),
    }
    local save_response = function() save(arm, response) end
    if vim.uv.fs_stat(arm.location.metadata) then
      vim.ui.select({ "Overwrite", "Cancel" }, {
        prompt = ("Example '%s' already exists"):format(name),
      }, function(choice)
        if choice == "Overwrite" then save_response() end
      end)
    else
      save_response()
    end
  end)
end

function M.save_response(response, source_buf)
  if type(response) ~= "table" then return end
  source_buf = source_buf or tonumber(response._kulala_source_buf) or vim.api.nvim_get_current_buf()
  local request_name = vim.trim(tostring(response.name or ""))
  if request_name == "" then
    local block = request_block(source_buf)
    request_name = block and block.name or ""
  end
  if request_name == "" then
    notify("kulala_example_request_unnamed")
    return
  end
  prompt_save_response(response, source_buf, request_name)
end

function M.rename_item(item, name)
  if not item or type(item.metadata) ~= "table" then return nil end
  name = vim.trim(tostring(name or ""))
  if name == "" then return nil end
  local metadata = item.metadata
  local source_path = vim.fs.joinpath(metadata.project_root, metadata.source)
  local target = locator(metadata.project_root, source_path, metadata.request_name, name)
  if target.metadata ~= item.metadata_path and vim.uv.fs_stat(target.metadata) then
    return nil, "example already exists"
  end
  local renamed, error = vim.uv.fs_rename(vim.fs.dirname(item.metadata_path), target.directory)
  if not renamed then return nil, error end
  metadata.name = name
  local written, write_error = atomic_write(target.metadata, vim.json.encode(metadata))
  if not written then return nil, write_error end
  refresh_project(metadata.project_root)
  return load_item(target.metadata)
end

function M.delete_item(item)
  if not item then return false end
  local deleted = vim.fn.delete(vim.fs.dirname(item.metadata_path), "rf") == 0
  if deleted then refresh_project(item.metadata and item.metadata.project_root) end
  return deleted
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
  if win ~= -1 and source_buf and vim.api.nvim_buf_is_valid(source_buf) and vim.api.nvim_win_is_valid(win) then
    local was_fixed = vim.wo[win].winfixbuf
    if was_fixed then vim.wo[win].winfixbuf = false end
    vim.api.nvim_win_set_buf(win, source_buf)
    if vim.api.nvim_win_is_valid(win) then vim.wo[win].winfixbuf = false end
    pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, line), 0 })
  end
  if vim.api.nvim_buf_is_valid(viewer) then vim.api.nvim_buf_delete(viewer, { force = true }) end
end

function M.open_example(item, source_buf, source_win)
  if not item or type(item.body) ~= "string" then return nil end
  source_buf = source_buf or vim.api.nvim_get_current_buf()
  if source_win and vim.api.nvim_win_is_valid(source_win) and vim.wo[source_win].winfixbuf then source_win = nil end
  if not source_win or not vim.api.nvim_win_is_valid(source_win) then source_win = vim.fn.bufwinid(source_buf) end
  if source_win and vim.api.nvim_win_is_valid(source_win) and vim.wo[source_win].winfixbuf then source_win = nil end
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
  vim.keymap.set(
    "n",
    "q",
    function() restore_source(bufnr) end,
    { buf = bufnr, silent = true, desc = "Kulala: Close Example" }
  )
  vim.keymap.set(
    "n",
    "<CR>",
    function() restore_source(bufnr) end,
    { buf = bufnr, silent = true, desc = "Kulala: Jump to Example Request" }
  )

  vim.api.nvim_win_set_buf(source_win, bufnr)
  vim.api.nvim_set_current_win(source_win)
  pcall(vim.treesitter.start, bufnr, item.metadata.body_file == "response.json" and "json" or nil)
  return bufnr
end

function M.browse(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype == "kulala_result" then bufnr = tonumber(vim.b[bufnr].kulala_source_buf) or bufnr end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local root = project_root(bufnr)
  local items = root and M.list(root) or {}
  if #items == 0 then
    notify("kulala_example_none")
    return
  end

  local block = request_block(bufnr)
  local current_source = relative_source(root, normalize(vim.api.nvim_buf_get_name(bufnr)))
  local original_order = {}
  for index, item in ipairs(items) do
    original_order[item] = index
  end
  table.sort(items, function(a, b)
    local a_same_source = vim.fs.normalize(tostring(a.metadata.source or "")) == current_source
    local b_same_source = vim.fs.normalize(tostring(b.metadata.source or "")) == current_source
    local a_same_request = a_same_source and block and block.name and a.metadata.request_name == block.name
    local b_same_request = b_same_source and block and block.name and b.metadata.request_name == block.name
    local a_priority = a_same_request and 0 or (a_same_source and 1 or 2)
    local b_priority = b_same_request and 0 or (b_same_source and 1 or 2)
    if a_priority ~= b_priority then return a_priority < b_priority end
    if a_priority == 2 then return original_order[a] < original_order[b] end
    return tostring(a.metadata.saved_at or "") > tostring(b.metadata.saved_at or "")
  end)
  for _, item in ipairs(items) do
    item.current_source = vim.fs.normalize(tostring(item.metadata.source or "")) == current_source
  end

  local source_win = vim.fn.bufwinid(bufnr)
  require("snacks").picker({
    title = "Kulala Examples",
    items = items,
    format = function(item)
      return {
        { item.current_source and "● " or "  ", item.current_source and "DiagnosticInfo" or "Normal" },
        { tostring(item.metadata.name), "Normal" },
        { ("  %s"):format(item.metadata.request_name), "Comment" },
        { ("  ↳ %s"):format(item.metadata.source or "unknown source"), "Directory" },
        { ("  %s"):format(item.metadata.status), "DiagnosticInfo" },
        { ("  [%s]"):format(item.metadata.environment or "none"), "Special" },
      }
    end,
    preview = preview,
    win = {
      input = {
        keys = {
          ["<C-x>"] = {
            function()
              local picker = require("snacks").picker.get()[1]
              if not picker then return end
              local item = picker:selected({ fallback = true })[1]
              if not item then return end
              vim.ui.select({ "Delete", "Cancel" }, {
                prompt = ("Delete example '%s'?"):format(item.metadata.name),
              }, function(choice)
                if choice ~= "Delete" then return end
                if M.delete_item(item) then
                  picker:close()
                  vim.schedule(function() M.browse(bufnr) end)
                end
              end)
            end,
            mode = { "n", "i" },
          },
          ["<C-r>"] = {
            function()
              local picker = require("snacks").picker.get()[1]
              if not picker then return end
              local item = picker:selected({ fallback = true })[1]
              if not item then return end
              vim.ui.input({ prompt = "New example name: ", default = item.metadata.name }, function(name)
                if not name or vim.trim(name) == "" then return end
                local renamed = M.rename_item(item, name)
                if renamed then
                  picker:close()
                  vim.schedule(function() M.browse(bufnr) end)
                end
              end)
            end,
            mode = { "n", "i" },
          },
        },
      },
    },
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

  local group = vim.api.nvim_create_augroup("KulalaExampleIndicators", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost" }, {
    group = group,
    pattern = { "*.http", "*.rest" },
    callback = function(args) M.refresh(args.buf) end,
  })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      local bufnr = vim.api.nvim_get_current_buf()
      if vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest" then M.refresh(bufnr) end
    end,
  })
  vim.schedule(function()
    local bufnr = vim.api.nvim_get_current_buf()
    if vim.api.nvim_buf_is_valid(bufnr) and (vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest") then
      M.refresh(bufnr)
    end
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
    while #armed > 0 do
      remove_arm(armed[1])
    end
    for id in pairs(pending) do
      pending[id] = nil
    end
  end,
  set_storage_root = function(path) storage_root_override = path end,
}

return M
