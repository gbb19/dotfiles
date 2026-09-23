-- Snacks entry point: package registration, setup, and domain orchestration.

require("core.packages").add("snacks")
local cached_startup_time = nil
vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    if _G.startup_start_time then cached_startup_time = (vim.uv.hrtime() - _G.startup_start_time) / 1e6 end
  end,
})

local ok, snacks = pcall(require, "snacks")
if not ok then
  require("core.notify").notify("config_snacks_failed", tostring(snacks), { title = "Neovim config" })
  return
end

-- Snacks currently gives every dashboard instance the same augroup name and
-- clears that group when opening a new dashboard.  Older dashboard buffers
-- still have BufWipeout callbacks pointing at the cleared group, which makes
-- their eventual cleanup fail with E367.  The compatibility wrapper changes
-- only dashboard creation and automatically disables itself when the guarded
-- deletion from PR #2917 (fix commit f9969a5) is present upstream.
require("plugins.snacks.dashboard_compat").install(snacks)
require("plugins.snacks.scope_compat").install(snacks)

local picker_resume = require("plugins.snacks.resume")
local dashboard_filter = require("plugins.snacks.dashboard_filter")
local dashboard_git = require("plugins.snacks.dashboard_git")
local picker_files = require("plugins.snacks.files")
local picker_format = require("plugins.snacks.format")
local picker_layout = require("plugins.snacks.layout")

local dashboard_width = 74
local dashboard_pane_gap = 6

local function dashboard_key(icon, key, desc, action)
  return {
    icon = icon,
    key = key,
    desc = desc,
    action = action,
    text = {
      { icon, hl = "SnacksDashboardIcon" },
      { desc, hl = "SnacksDashboardDesc", width = 68 },
      { " " .. key, hl = "SnacksDashboardKey" },
    },
  }
end

local function truncate_left(text, max_width)
  if vim.fn.strdisplaywidth(text) <= max_width then return text end
  while text ~= "" and vim.fn.strdisplaywidth("…" .. text) > max_width do
    text = vim.fn.strcharpart(text, 1)
  end
  return "…" .. text
end

local function dashboard_file(item, ctx)
  local path = vim.fn.fnamemodify(item.file, ":~")
  local name = vim.fn.fnamemodify(path, ":t")
  local directory = vim.fn.fnamemodify(path, ":h")
  directory = directory == "." and "" or directory .. "/"
  directory = truncate_left(directory, math.max((ctx.width or dashboard_width) - 4, 20))
  return {
    { name, hl = "SnacksDashboardFileName" },
    { "\n" .. directory, hl = "SnacksDashboardPath" },
  }
end

local function dashboard_stats()
  local version = vim.version()
  local stats = string.format("Neovim v%d.%d.%d", version.major, version.minor, version.patch)
  local duration = cached_startup_time
  if not duration and _G.startup_start_time then duration = (vim.uv.hrtime() - _G.startup_start_time) / 1e6 end
  return stats, duration and string.format("%.2fms", duration) or nil
end

local function dashboard_cat(dashboard)
  return {
    text = { { dashboard.opts.preset.header, hl = "SnacksDashboardHeader" } },
  }
end

local function dashboard_footer(dashboard)
  local text = {}
  local branch = dashboard_git.section()
  if branch then
    vim.list_extend(text, vim.deepcopy(branch.text))
    text[#text + 1] = { "  •  ", hl = "SnacksDashboardPath" }
  end
  local stats, duration = dashboard_stats()
  text[#text + 1] = { stats, hl = "SnacksDashboardDesc" }
  if duration then
    text[#text + 1] = { "  •  ", hl = "SnacksDashboardPath" }
    text[#text + 1] = { duration, hl = "SnacksDashboardDesc" }
  end

  local panes =
    math.max(1, math.floor((dashboard:size().width + dashboard_pane_gap) / (dashboard_width + dashboard_pane_gap)))
  if panes < 2 then return { align = "center", padding = 1, text = text } end

  local content_width = 0
  for _, chunk in ipairs(text) do
    content_width = content_width + vim.api.nvim_strwidth(chunk[1])
  end
  local total_width = dashboard_width * 2 + dashboard_pane_gap
  local render_shift = math.floor((total_width - dashboard_width) / 2)
  local left = math.max(math.floor((total_width - content_width) / 2) + render_shift, 0)
  table.insert(text, 1, { (" "):rep(left) })
  text[#text + 1] = { (" "):rep(math.max(total_width - left - content_width, 0)) }
  return { padding = 1, text = text }
end

snacks.setup({
  bigfile = { enabled = true },
  dashboard = {
    enabled = true,
    width = dashboard_width,
    pane_gap = dashboard_pane_gap,
    formats = {
      file = dashboard_file,
    },
    preset = {
      header = [[
                                       :::::::::::::::::::::::::::::::
                                      ::::::::::::::::::::::::::::::::
                                         :::::::::::::::::::::::::::::
                                         :::::::::::::::::::::::::::::
                                          ::::::::::::::::::::::::::::
                                          ::::::::::::::::::::::::::::
                                           :::::::::::::::::::::::::::
                                          ::::::::::::::::::::::::::::
         :                        ::       :::::::::::::::::::::::::::
        -::::                 ::-++=:        :::::::::::::::::::::::::
       :---:            ::::::-+*++=::       :::::::::::::::::::::::::
       :--          :::::-------=+*=-:         :::::::::::::::::::::::
                 ::::-:------------=-:         :::::::::::::::::::::::
                :::::-------=====----:        :    :::::::::::::::::::
            ---+-::-----+*++++=====---:           :---::::::::::::::::
          :*@@*-::-----==*@@@#======--:      :   :--=---::::::::::::::
          -*##-::::++====+#%#*======---:         :-=====-:::::::::::::
       :: :::::::-=============+=====--:        :--=====-- :::::::::::
        :::::::------================--:         ::--===-- :::::::::::
         ::::::-------==============---:            :-==-:      ::::::
         :::::---------============---::::::         :---:
         :::::-------------------------:-----:      :---:
          ::::::---------------------:---------:------:
           :::::----------------------------------:::
             :::::-----------------------------::
              :::::---------=====---------------:
               :::::-----=========--------------:
                :::-------========--------------:
               :::---------=======-------====---:
               ::::----------====---==========-:
               :::-----------====-============-:
               :----=---::::-=======-:-+++++==-
               :--===:    ::-======-: :=++++==:
               :--==:     ::-======-   :=++++-
               :-===       :-==----::::-+****--::::-::::::::::::::::::
               :::-:::::: -=+*+=--------------------------::::::::::::]],
      keys = {
        dashboard_key(" ", "f", "Find File", ":lua Snacks.dashboard.pick('files')"),
        dashboard_key(" ", "r", "Recent Files", ":lua Snacks.dashboard.pick('recent')"),
        dashboard_key(" ", "g", "Find Text", ":lua Snacks.dashboard.pick('live_grep')"),
        dashboard_key(" ", "p", "Project Setup", function() require("core.commands.project_setup").open() end),
        dashboard_key(
          " ",
          "s",
          "Restore Workspace Session",
          function() require("core.workspace_session").restore() end
        ),
        dashboard_key(" ", "c", "Config", ":lua Snacks.dashboard.pick('files', {cwd = vim.fn.stdpath('config')})"),
        dashboard_key(" ", "q", "Quit", ":qa"),
      },
    },
    sections = {
      { pane = 1, dashboard_cat },
      { pane = 1, align = "center", text = { { ("─"):rep(70), hl = "SnacksDashboardPath" } } },
      { pane = 2, icon = " ", title = "Keymaps", section = "keys", gap = 1, indent = 2, padding = 1 },
      {
        pane = 2,
        icon = " ",
        title = "Recent Files",
        section = "recent_files",
        limit = 5,
        filter = dashboard_filter.allow,
        indent = 2,
        padding = 1,
      },
      {
        pane = 2,
        icon = " ",
        title = "Projects",
        section = "projects",
        limit = 5,
        filter = dashboard_filter.allow,
        indent = 2,
        padding = 1,
      },
      { pane = 1, dashboard_footer },
    },
  },
  input = { enabled = true },
  picker = {
    enabled = true,
    config = function(opts) require("plugins.snacks.review_preview").configure(opts) end,
    ui_select = true,
    layout = picker_layout.wide(),
    layouts = {
      wide_default = {
        layout = {
          box = "horizontal",
          width = 0.9,
          min_width = 140,
          height = 0.9,
          {
            box = "vertical",
            border = true,
            title = "{title} {live} {flags}",
            { win = "input", height = 1, border = "bottom" },
            { win = "list", border = "none" },
          },
          { win = "preview", title = "{preview}", border = true, width = 0.44 },
        },
      },
      wide_vertical = {
        layout = {
          backdrop = false,
          width = 0.65,
          min_width = 90,
          height = 0.9,
          min_height = 30,
          box = "vertical",
          border = true,
          title = "{title} {live} {flags}",
          { win = "input", height = 1, border = "bottom" },
          { win = "list", border = "none" },
          { win = "preview", title = "{preview}", height = 0.4, border = "top" },
        },
      },
    },
    sources = {
      files = picker_files.source_config(),
      grep = { format = picker_format.fixed_grep_file },
    },
    win = {
      input = {
        keys = {
          ["<C-d>"] = { "preview_scroll_down", mode = { "i", "n" } },
          ["<C-u>"] = { "preview_scroll_up", mode = { "i", "n" } },
          ["<M-h>"] = { "preview_scroll_left", mode = { "i", "n" } },
          ["<M-l>"] = { "preview_scroll_right", mode = { "i", "n" } },
          ["<C-l>"] = { "clear_search", mode = { "i", "n" } },
        },
      },
    },
    actions = { clear_search = function(picker) picker.input:set("", "") end },
  },
  notifier = { enabled = true },
  scope = {
    enabled = true,
    cursor = false,
    edge = true,
    treesitter = {
      enabled = true,
      injections = true,
      blocks = { enabled = false },
    },
  },
  indent = {
    enabled = true,
    char = "│",
    animate = { enabled = false },
    scope = {
      enabled = true,
      underline = true,
      cursor = false,
      edge = true,
      treesitter = {
        enabled = true,
        injections = true,
        blocks = { enabled = false },
      },
    },
  },
  words = { enabled = true },
})
dashboard_git.setup()

local function ensure_unfixed_window()
  if vim.bo.filetype == "kulala_result" then
    local win = require("plugins.kulala.results").ensure_editor_window()
    if win then return win end
    require("core.notify").notify("kulala_result_locked", nil, { title = "Kulala Results", timeout = 1500 })
    return nil
  end
  if vim.wo.winfixbuf then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_is_valid(win) and not vim.wo[win].winfixbuf then
        vim.api.nvim_set_current_win(win)
        return win
      end
    end
    vim.wo.winfixbuf = false
  end
  return vim.api.nvim_get_current_win()
end

require("plugins.snacks.keymaps").setup({ ensure_unfixed_window = ensure_unfixed_window, picker_resume = picker_resume })
require("plugins.snacks.buffers").setup(ensure_unfixed_window)

return {}
