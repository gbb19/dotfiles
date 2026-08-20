-- Stateful grep picker filters and resume workflow.

local M = {}

local states = {}
local input_generation = 0
local active_input = nil

local function state_bucket()
  local root = require("core.workspace_tabs").root() or "__default"
  states[root] = states[root]
    or {
      last_include = nil,
      last_exclude = nil,
      last_search = "",
      reset_pending = false,
    }
  return states[root]
end

local function in_picker_buffer()
  local filetype = vim.bo.filetype
  return filetype == "snacks_picker_input" or filetype == "snacks_picker_list" or filetype == "snacks_picker_preview"
end

---Wrap vim.ui.input so an externally closed prompt cannot orphan its flow.
local function request_input(opts, callback)
  input_generation = input_generation + 1
  local record = { generation = input_generation, done = false, win = nil }
  active_input = record

  local function finish(value)
    if record.done or active_input ~= record then return end
    record.done = true
    active_input = nil
    callback(value)
  end

  local win = vim.ui.input(opts, finish)
  record.win = win
  if win and win.win and vim.api.nvim_win_is_valid(win.win) then
    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(win.win),
      once = true,
      callback = function()
        if record.done then return end
        vim.schedule(function() finish(nil) end)
      end,
    })
  end
end

local function build_args(include, exclude)
  local args = {}
  for _, pattern in ipairs(vim.split(include or "", "[,%s]+", { trimempty = true })) do
    vim.list_extend(args, { "--glob", pattern })
  end
  for _, pattern in ipairs(vim.split(exclude or "", "[,%s]+", { trimempty = true })) do
    vim.list_extend(args, { "--glob", "!" .. pattern })
  end
  return args
end

local function reset_filters(state)
  state.last_include = nil
  state.last_exclude = nil
  state.last_search = ""
end

--- Register the stateful grep picker mappings.
--- @param opts { ensure_unfixed_window: function, picker_resume: table }
function M.setup(opts)
  local function open_grep(include, exclude, search)
    if not opts.ensure_unfixed_window() then return end
    local state = state_bucket()
    local args = build_args(include, exclude)
    state.reset_pending = false

    opts.picker_resume.open("grep", Snacks.picker.grep, {
      args = #args > 0 and args or nil,
      search = search,
      win = {
        input = {
          keys = {
            ["<C-c>"] = { "grep_force_reset", mode = { "i", "n" } },
          },
        },
      },
      actions = {
        grep_force_reset = function(picker)
          state.reset_pending = true
          picker:close()
        end,
      },
      on_close = function(picker)
        local query = picker.input.filter.search
        if state.reset_pending or not query or vim.trim(query) == "" then
          reset_filters(state)
          return
        end
        state.last_search = query
      end,
    })
  end

  vim.keymap.set("n", "<leader>fg", function()
    -- This mapping is global, so it can otherwise start an Include prompt
    -- above an already-open picker. Closing that picker would leave the
    -- prompt orphaned because it is a separate floating window.
    if in_picker_buffer() then return end
    if not opts.ensure_unfixed_window() then return end
    local state = state_bucket()
    local has_resume_state = opts.picker_resume.has("grep")
    local force_filter_prompts = state.reset_pending

    if vim.v.count == 0 and has_resume_state and not force_filter_prompts then
      opts.picker_resume.resume("grep")
      return
    end

    request_input({
      prompt = "  Grep include (glob, Esc=skip): ",
      default = state.last_include or "",
    }, function(include)
      if include == nil then
        if has_resume_state and not force_filter_prompts then
          opts.picker_resume.resume("grep")
        else
          open_grep(state.last_include or "", state.last_exclude or "", state.last_search)
        end
        return
      end
      state.last_include = include

      request_input({
        prompt = "  Grep exclude (glob, Esc=skip): ",
        default = state.last_exclude or "",
      }, function(exclude)
        exclude = exclude or (state.last_exclude or "")
        state.last_exclude = exclude
        open_grep(state.last_include, exclude, state.last_search)
      end)
    end)
  end, { desc = "Live Grep (Resume; [count]=edit filters)" })

  vim.keymap.set("n", "<leader>fG", function()
    if not opts.ensure_unfixed_window() then return end
    reset_filters(state_bucket())
    opts.picker_resume.open("grep", Snacks.picker.grep)
  end, { desc = "Live Grep (Fresh Search)" })
end

return M
