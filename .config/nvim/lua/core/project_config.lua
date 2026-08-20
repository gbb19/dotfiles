-- Secure project-local configuration loader with an in-editor review popup.

local M = {
  pending = {},
}

local config_names = { ".nvim.lua", ".nvimrc", ".exrc" }

local function trust_file() return vim.fs.joinpath(vim.fn.stdpath("state"), "trust") end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  return contents
end

local function read_trust(path)
  local entries = {}
  local contents = read_file(path)
  if not contents then return entries end
  for line in vim.gsplit(contents, "\n") do
    local hash, file = line:match("^(%S+) (.+)$")
    if hash and file then entries[file] = hash end
  end
  return entries
end

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Project Config" }) end

---Find project-local configuration files using Neovim's native search order.
---@param cwd? string
---@return string[]
function M.discover(cwd)
  return vim.fs.find(config_names, {
    path = cwd or vim.fn.getcwd(),
    type = "file",
    upward = true,
    limit = math.huge,
  })
end

---Classify a file without invoking vim.secure.read()'s blocking prompt.
---@param path string
---@param database? string
---@return "allowed"|"denied"|"unknown" status
---@return string|nil contents
---@return string|nil fullpath
---@return string|nil hash
function M.classify(path, database)
  local fullpath = vim.uv.fs_realpath(vim.fs.normalize(path))
  if not fullpath then return "unknown", nil, nil, nil end
  local contents = read_file(fullpath)
  if contents == nil then return "unknown", nil, fullpath, nil end

  local hash = vim.fn.sha256(contents)
  local trusted = read_trust(database or trust_file())[fullpath]
  if trusted == "!" then return "denied", contents, fullpath, hash end
  if trusted == hash then return "allowed", contents, fullpath, hash end
  return "unknown", contents, fullpath, hash
end

---Find only undecided or changed project configs without executing trusted code.
---@param cwd? string
---@param database? string
---@return string[]
function M.scan_pending(cwd, database)
  local pending = {}
  for _, path in ipairs(M.discover(cwd)) do
    local status, _, fullpath = M.classify(path, database)
    if status == "unknown" and fullpath then pending[#pending + 1] = fullpath end
  end
  return pending
end

local function execute(path, contents)
  if vim.endswith(path, ".lua") then
    local chunk, load_error = loadstring(contents, "@" .. path)
    if not chunk then error(load_error) end
    chunk()
  else
    vim.api.nvim_exec2(contents, {})
  end
end

---Load only files whose current content hash is already trusted.
---@param cwd? string
---@param opts? { database?: string, execute?: fun(path: string, contents: string) }
---@return string[] pending
function M.load_trusted(cwd, opts)
  opts = opts or {}
  M.pending = {}

  for _, path in ipairs(M.discover(cwd)) do
    local status, contents, fullpath = M.classify(path, opts.database)
    if status == "allowed" and contents and fullpath then
      -- Preserve native exrc's "set noexrc to stop parent search" contract
      -- while keeping the native loader disabled outside this boundary.
      vim.o.exrc = true
      local ok, err = pcall(opts.execute or execute, fullpath, contents)
      local continue = vim.o.exrc
      vim.o.exrc = false
      if not ok then notify("project_config_load_failed", tostring(err)) end
      if not continue then break end
    elseif status == "unknown" and fullpath then
      M.pending[#M.pending + 1] = fullpath
    end
  end

  return M.pending
end

local function popup_size(buf)
  local width = math.max(24, math.min(math.floor(vim.o.columns * 0.8), vim.o.columns - 4))
  local max_height = math.max(4, vim.o.lines - 6)
  local height = math.max(4, math.min(vim.api.nvim_buf_line_count(buf), math.floor(vim.o.lines * 0.7), max_height))
  return width, height
end

local function buffer_contents(buf)
  local newline = vim.bo[buf].fileformat == "dos" and "\r\n" or "\n"
  local contents = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), newline)
  return vim.bo[buf].endofline and (contents .. newline) or contents
end

local function create_preview_buffer(fullpath, contents)
  if contents:find("\0", 1, true) then return nil, false, "project config contains NUL bytes" end

  local existing = vim.fn.bufnr(fullpath)
  if existing >= 0 then
    if not vim.api.nvim_buf_is_loaded(existing) then
      return nil, false, "close the existing unloaded project config buffer and review again"
    end
    if vim.bo[existing].modified or buffer_contents(existing) ~= contents then
      return nil, false, "save or discard project config changes before trusting"
    end
    return existing, false, nil
  end

  -- Populate a scratch buffer directly from bytes. This deliberately avoids
  -- :edit/bufload, BufRead/FileType autocommands, modelines, and swap files.
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, fullpath)
  local has_eol = contents:sub(-1) == "\n"
  local body = has_eol and contents:sub(1, -2) or contents
  local lines = vim.split(body, "\n", { plain = true })
  if #lines == 0 then lines = { "" } end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].fileformat = "unix"
  vim.bo[buf].endofline = has_eol
  vim.bo[buf].fixendofline = false
  vim.bo[buf].modified = false
  return buf, true, nil
end

---Show a read-only file buffer in a floating trust review.
---@param path string
---@param opts? {
---  trust?: fun(opts: table): boolean, string,
---  restart?: function,
---  notify?: fun(key: string, detail?: string),
---  on_close?: function,
---}
---@return integer|nil win
---@return integer|nil buf
function M.review(path, opts)
  opts = opts or {}
  local notify_user = opts.notify or notify
  local update_trust = opts.trust or vim.secure.trust
  local fullpath = vim.uv.fs_realpath(vim.fs.normalize(path))
  if not fullpath then
    notify_user("project_config_trust_failed", "project config no longer exists")
    return nil, nil
  end

  local reviewed_contents = read_file(fullpath)
  if reviewed_contents == nil then
    notify_user("project_config_trust_failed", "could not read project config")
    return nil, nil
  end

  local buf, created, preview_error = create_preview_buffer(fullpath, reviewed_contents)
  if not buf then
    notify_user("project_config_trust_failed", preview_error)
    return nil, nil
  end
  local original_options = {
    buflisted = vim.bo[buf].buflisted,
    modeline = vim.bo[buf].modeline,
    modifiable = vim.bo[buf].modifiable,
    readonly = vim.bo[buf].readonly,
    swapfile = vim.bo[buf].swapfile,
  }
  vim.bo[buf].buflisted = false
  vim.bo[buf].modeline = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  vim.bo[buf].swapfile = false

  local width, height = popup_size(buf)
  local display_path = vim.fn.fnamemodify(fullpath, ":~:.")
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Review project config · " .. display_path .. " ",
    title_pos = "center",
    footer = " t Trust & restart · d Deny · Esc Later ",
    footer_pos = "center",
  })
  vim.wo[win].cursorline = true
  vim.wo[win].number = true
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].wrap = false
  vim.wo[win].winfixbuf = true

  local closed = false
  local win_closed_autocmd
  local function finish(continue)
    if closed then return end
    closed = true
    if win_closed_autocmd then pcall(vim.api.nvim_del_autocmd, win_closed_autocmd) end
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if created and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    elseif vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].buflisted = original_options.buflisted
      vim.bo[buf].modeline = original_options.modeline
      vim.bo[buf].modifiable = original_options.modifiable
      vim.bo[buf].readonly = original_options.readonly
      vim.bo[buf].swapfile = original_options.swapfile
    end
    if continue and opts.on_close then vim.schedule(opts.on_close) end
  end

  local function trust_and_restart()
    if read_file(fullpath) ~= reviewed_contents then
      notify_user("project_config_trust_failed", "file changed while being reviewed; reopen the review")
      return
    end
    local success, message = update_trust({ action = "allow", bufnr = buf })
    if not success then
      notify_user("project_config_trust_failed", message)
      return
    end
    finish(false)
    notify_user("project_config_trusted", display_path)
    vim.schedule(opts.restart or function() require("core.workspace_security").restart() end)
  end

  local function deny()
    local success, message = update_trust({ action = "deny", bufnr = buf })
    if not success then
      notify_user("project_config_trust_failed", message)
      return
    end
    finish(true)
    notify_user("project_config_denied", display_path)
  end

  local map_opts = { buf = buf, nowait = true }
  vim.keymap.set("n", "t", trust_and_restart, vim.tbl_extend("force", map_opts, { desc = "Trust and Restart" }))
  vim.keymap.set("n", "d", deny, vim.tbl_extend("force", map_opts, { desc = "Deny Project Config" }))
  vim.keymap.set(
    "n",
    "<Esc>",
    function() finish(true) end,
    vim.tbl_extend("force", map_opts, { desc = "Decide Later" })
  )
  vim.keymap.set("n", "q", function() finish(true) end, vim.tbl_extend("force", map_opts, { desc = "Decide Later" }))

  win_closed_autocmd = vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function() finish(true) end,
  })
  return win, buf
end

local function review_next()
  local path = table.remove(M.pending, 1)
  if path then M.review(path, { on_close = review_next }) end
end

---Register the popup workflow after the main UI is ready.
function M.setup()
  vim.api.nvim_create_user_command("ProjectConfigReview", function()
    M.pending = M.scan_pending()
    review_next()
  end, { desc = "Review untrusted project-local configuration" })

  if #M.pending == 0 then return end
  vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("ProjectConfigTrust", { clear = true }),
    once = true,
    callback = function() vim.schedule(review_next) end,
  })
end

return M
