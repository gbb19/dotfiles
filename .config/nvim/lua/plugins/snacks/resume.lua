local M = {}

M.state = {}
M.states = {}

local function state_bucket()
  local root = require("core.workspace_tabs").root() or "__default"
  M.states[root] = M.states[root] or {}
  M.state = M.states[root]
  return M.state
end

---Capture the state needed to resume a picker without rerunning its finder.
---@param source string
---@param picker snacks.Picker
function M.capture(source, picker)
  local is_live = picker.opts and picker.opts.live
  local items = not is_live and ((picker.finder and picker.finder.items) or (picker.list and picker.list.items)) or nil
  state_bucket()[source] = {
    opts = picker.init_opts or {},
    selected = picker:selected({ fallback = false }),
    cursor = picker.list.cursor,
    topline = picker.list.top,
    filter = picker.input.filter,
    items = items and #items > 0 and items or nil,
  }
end

---Open a picker and capture its state when it closes.
---@param source string
---@param open fun(opts: table): snacks.Picker
---@param opts? table
---@return snacks.Picker
function M.open(source, open, opts)
  opts = opts or {}
  local on_close = opts.on_close
  opts.on_close = function(picker)
    if on_close then
      on_close(picker)
    end
    M.capture(source, picker)
  end
  return open(opts)
end

---@param source string
---@return boolean
function M.has(source)
  return state_bucket()[source] ~= nil
end

---Discard cached picker state whose results may no longer be valid.
---@param sources? string|string[]
function M.clear(sources)
  local state = state_bucket()
  if sources == nil then
    for source in pairs(state) do
      state[source] = nil
    end
    return
  end

  if type(sources) == "string" then sources = { sources } end
  for _, source in ipairs(sources) do state[source] = nil end
end

---Resume a captured picker with its cached items and viewport.
---@param source string
---@return snacks.Picker|nil
function M.resume(source)
  local state = state_bucket()[source]
  if not state then
    return nil
  end

  state.opts.pattern = state.filter.pattern
  state.opts.search = state.filter.search
  if state.items and not state.opts.live then
    state.opts.finder = function()
      return state.items
    end
  end

  local picker = Snacks.picker.pick(state.opts)
  if state.cursor and picker and picker.list then
    picker.list.target = { cursor = state.cursor, top = state.topline or 1 }
    picker.list.cursor = state.cursor
    if state.topline then
      picker.list.top = state.topline
    end
    pcall(function()
      picker.list:view(state.cursor, state.topline)
    end)
  end

  picker.list:set_selected(state.selected)
  picker.list:update()
  picker.input:update()
  picker.matcher.task:on(
    "done",
    vim.schedule_wrap(function()
      if picker.closed then
        return
      end
      if state.cursor then
        picker.list:view(state.cursor, state.topline)
        picker.list.target = nil
      end
    end)
  )
  return picker
end

return M
