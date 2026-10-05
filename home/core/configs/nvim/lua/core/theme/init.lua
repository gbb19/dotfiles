-- Own selection and shared UI colors; colorschemes still own syntax highlighting.
local M = {}
local providers = require("core.theme.providers")
local highlights = require("core.theme.highlights")
local state = require("core.theme.state")
local generation = 0
local palette
local state_path
local transaction

local function warn(key, detail)
  vim.schedule(function() require("core.notify").notify(key, detail) end)
end

local function background(value)
  if not value or vim.o.background == value then return end
  -- Changing background can reload the OLD colorscheme. The upcoming load owns it.
  local name = vim.g.colors_name
  vim.g.colors_name = nil
  vim.o.background = value
  vim.g.colors_name = name
end

function M.current()
  return {
    version = 1,
    colorscheme = providers.canonical(vim.g.colors_name or "default"),
    background = vim.o.background,
  }
end

function M.palette()
  if not palette then palette = providers.resolve(vim.g.colors_name or "default") end
  return vim.deepcopy(palette)
end

local function apply_highlights()
  for group, value in pairs(highlights.build(palette)) do
    vim.api.nvim_set_hl(0, group, value)
  end
end

local function changed()
  generation = generation + 1
  local revision, current = generation, M.current()
  palette = providers.resolve(current.colorscheme)
  -- Publish before consumers' ColorScheme handlers rebuild their derived colors.
  apply_highlights()
  vim.schedule(function()
    if generation ~= revision or not vim.deep_equal(current, M.current()) then return end
    -- Native plugin handlers may replace custom groups. Finish after those handlers.
    apply_highlights()
    local lualine = package.loaded.lualine
    if lualine then lualine.refresh({ place = { "statusline", "winbar", "tabline" } }) end
    vim.cmd.redraw()
  end)
end

local function load_scheme(name, bg)
  if type(name) ~= "string" or not name:match("^[%w_.-]+$") then error("Invalid colorscheme name") end
  name = providers.canonical(name)
  providers.configure(name)
  background(providers.background(name) or bg)
  vim.cmd.colorscheme(name)
end

--- Apply session-only by default. Persistence is an explicit, successful confirmation.
---@param name string
---@param opts? {save?: boolean, background?: string, quiet?: boolean}
---@return boolean, string?
function M.apply(name, opts)
  opts = opts or {}
  local previous = M.current()
  local ok, err = pcall(load_scheme, name, opts.background)
  if not ok then
    local restored = pcall(load_scheme, previous.colorscheme, previous.background)
    if not restored then pcall(load_scheme, "default", previous.background) end
    if not opts.quiet then warn("theme_load_failed", tostring(err)) end
    return false, tostring(err)
  end
  if opts.save then
    local saved, save_err = state.write(state_path, M.current())
    if not saved then
      if not opts.quiet then warn("theme_state_failed", tostring(save_err)) end
      return false, save_err
    end
  end
  return true
end

function M.names()
  local seen, names = {}, {}
  for _, name in ipairs(vim.fn.getcompletion("", "color")) do
    name = providers.canonical(name)
    if not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

--- A preview transaction is independent of Snacks, so close/race behavior is testable.
function M.begin_preview()
  if transaction then transaction.cancel() end
  local original = M.current()
  local ticket, active = 0, true
  local preview = {}
  transaction = preview
  function preview.preview(name)
    ticket = ticket + 1
    local request = ticket
    vim.schedule(function()
      if not active or request ~= ticket then return end
      M.apply(name, { quiet = true })
    end)
  end
  function preview.cancel()
    if not active then return end
    active = false
    ticket = ticket + 1
    if transaction == preview then transaction = nil end
    M.apply(original.colorscheme, { background = original.background, quiet = true })
  end
  function preview.confirm(name)
    if not active then return false end
    ticket = ticket + 1
    local ok = M.apply(name, { save = true })
    if ok then
      active = false
      if transaction == preview then transaction = nil end
    end
    return ok
  end
  return preview
end

function M.picker() return require("core.theme.picker").open(M) end

---@param opts? {state_path?: string}
function M.setup(opts)
  opts = opts or {}
  state_path = opts.state_path
    or vim.g.theme_test_state_path
    or vim.fs.joinpath(vim.fn.stdpath("state"), "theme", "selection.json")
  local group = vim.api.nvim_create_augroup("ConfigTheme", { clear = true })
  vim.api.nvim_create_autocmd("ColorSchemePre", {
    group = group,
    callback = function(event)
      providers.configure(event.match)
      background(providers.background(event.match))
    end,
  })
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = changed })
  vim.api.nvim_create_user_command("Theme", function(args)
    if args.args == "" then
      M.picker()
    else
      M.apply(args.args, { save = true })
    end
  end, {
    nargs = "?",
    complete = function(prefix)
      return vim.tbl_filter(function(name) return vim.startswith(name, prefix) end, M.names())
    end,
    desc = "Preview or select and save a global theme",
    force = true,
  })
  local saved, err = state.read(state_path)
  if err then warn("theme_state_failed", err) end
  if saved and M.apply(saved.colorscheme, { background = saved.background, quiet = true }) then return end
  if saved then warn("theme_load_failed", saved.colorscheme .. "; using OneDark") end
  if not M.apply("onedark", { quiet = true }) then M.apply("default") end
end

return M
