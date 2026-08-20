-- Shared asynchronous GraphQL navigation search.

local M = {}

local function regex_escape(value) return tostring(value):gsub("([\\%^%$%.%[%]%*%+%-%?%(%)|{}])", "\\%1") end

---@param line string
---@return table|nil
function M.parse_vimgrep(line)
  if type(line) ~= "string" then return nil end
  -- Greedy path matching preserves both spaces and colons in filenames; the
  -- final two numeric fields are unambiguous in ripgrep's vimgrep format.
  local filename, lnum, col, text = line:match("^(.*):(%d+):(%d+):(.*)$")
  if not filename or not lnum or not col then return nil end
  return {
    filename = filename,
    lnum = tonumber(lnum),
    col = tonumber(col),
    text = text or "",
  }
end

local function parse_grep(line)
  local item = M.parse_vimgrep(line)
  if item then return item end
  local filename, lnum, text = line:match("^(.*):(%d+):(.*)$")
  if not filename or not lnum then return nil end
  return { filename = filename, lnum = tonumber(lnum), col = 1, text = text or "" }
end

local function workspace_cwd(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path ~= "" then
      local ok_tabs, tabs = pcall(require, "core.workspace_tabs")
      if ok_tabs and type(tabs.buffer_root) == "function" then
        local root = tabs.buffer_root(bufnr)
        if type(root) == "string" and root ~= "" then return root end
      end
      local ok_security, security = pcall(require, "core.workspace_security")
      if ok_security and type(security.resolve_root) == "function" then return security.resolve_root(path) end
      return vim.fs.dirname(path)
    end
  end
  local ok_security, security = pcall(require, "core.workspace_security")
  if ok_security and type(security.resolve_root) == "function" then return security.resolve_root(vim.fn.getcwd()) end
  return vim.fn.getcwd()
end

local function build_command(tool, opts, pattern)
  opts = opts or {}
  if tool == "rg" then
    local command = { "rg", "--vimgrep", "--no-heading", "--color", "never" }
    if opts.literal then command[#command + 1] = "--fixed-strings" end
    if opts.word then command[#command + 1] = "-w" end
    command[#command + 1] = "-g"
    command[#command + 1] = opts.glob or "*.graphql"
    command[#command + 1] = "--"
    command[#command + 1] = pattern
    return command
  end

  -- BSD and GNU grep both understand recursive search and argv-separated
  -- patterns. Filter to GraphQL files after parsing instead of relying on a
  -- GNU-only file-filter option. `-F` is required for literal symbols; plain
  -- grep otherwise treats them as a basic regular expression.
  local command = { "grep", "-R", "-n", "-H" }
  command[#command + 1] = opts.literal and "-F" or "-E"
  if opts.word then command[#command + 1] = "-w" end
  command[#command + 1] = "--"
  command[#command + 1] = pattern
  command[#command + 1] = "."
  return command
end

---@param opts table
---@param callback fun(items: table[]|nil, error: table|nil)
function M.search(opts, callback)
  opts = opts or {}
  local pattern = tostring(opts.pattern or "")
  if pattern == "" then
    callback({}, nil)
    return
  end

  local tool
  if vim.fn.executable("rg") == 1 then
    tool = "rg"
  elseif vim.fn.executable("grep") == 1 then
    tool = "grep"
  else
    callback(nil, { unavailable = true, message = "Neither ripgrep nor grep is installed" })
    return
  end

  local command = build_command(tool, opts, pattern)

  local ok, process = pcall(
    vim.system,
    command,
    {
      text = true,
      cwd = opts.cwd or workspace_cwd(opts.bufnr),
    },
    vim.schedule_wrap(function(result)
      result = result or {}
      local items = {}
      for _, line in ipairs(vim.split(result.stdout or "", "\n", { plain = true, trimempty = true })) do
        local item = tool == "rg" and M.parse_vimgrep(line) or parse_grep(line)
        if item and (tool == "rg" or item.filename:match("%.graphql$")) then
          if not vim.startswith(item.filename, "/") then
            item.filename = vim.fs.normalize(vim.fs.joinpath(opts.cwd or workspace_cwd(opts.bufnr), item.filename))
          end
          items[#items + 1] = item
        end
      end
      if (result.code or 0) > 1 and #items == 0 then
        callback(nil, { message = vim.trim(result.stderr or "Search failed"), code = result.code })
        return
      end
      callback(items, nil)
    end)
  )

  if not ok then callback(nil, { message = tostring(process), unavailable = true }) end
  return process
end

function M.definition_pattern(symbol)
  return "^(type|input|enum|interface|scalar|union)[[:space:]]+" .. regex_escape(symbol) .. "\\b"
end

function M.reference_pattern(symbol) return symbol end

function M.quickfix(items, title)
  local qf = {}
  for _, item in ipairs(items or {}) do
    qf[#qf + 1] = {
      filename = item.filename,
      lnum = item.lnum,
      col = item.col,
      text = item.text,
    }
  end
  vim.fn.setqflist({}, " ", { title = title or "GraphQL Search", items = qf })
  if #qf > 0 then vim.cmd("copen") end
  return #qf
end

---@param path string
---@param callback fun(content: string|nil, error: string|nil)
function M.read_file_async(path, callback)
  local uv = vim.uv
  uv.fs_open(path, "r", 420, function(open_error, fd)
    if open_error or not fd then
      vim.schedule(function() callback(nil, tostring(open_error or "could not open file")) end)
      return
    end
    uv.fs_fstat(fd, function(stat_error, stat)
      if stat_error or not stat then
        uv.fs_close(fd)
        vim.schedule(function() callback(nil, tostring(stat_error or "could not stat file")) end)
        return
      end
      local size = math.min(tonumber(stat.size) or 0, 4 * 1024 * 1024)
      uv.fs_read(fd, size, 0, function(read_error, data)
        uv.fs_close(fd)
        vim.schedule(function()
          if read_error then
            callback(nil, tostring(read_error))
          else
            callback(data or "", nil)
          end
        end)
      end)
    end)
  end)
end

function M.extract_block(content, start_line)
  local lines = vim.split(content or "", "\n", { plain = true })
  local result, opened, depth = {}, false, 0
  for index = tonumber(start_line) or 1, #lines do
    local line = lines[index]
    result[#result + 1] = line
    local opens = select(2, line:gsub("{", ""))
    local closes = select(2, line:gsub("}", ""))
    depth = depth + opens - closes
    if line:find("{", 1, true) then opened = true end
    if opened and depth <= 0 then break end
    if #result >= 50 then break end
  end
  return result
end

M._test = {
  regex_escape = regex_escape,
  parse_grep = parse_grep,
  build_command = build_command,
  workspace_cwd = workspace_cwd,
}

return M
