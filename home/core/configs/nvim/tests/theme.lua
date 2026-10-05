local theme = require("core.theme")
local state = require("core.theme.state")
local palette_util = require("core.theme.palette")
local assertions = 0
local function check(value, message)
  assertions = assertions + 1
  assert(value, message)
end
local function flush()
  local done = false
  vim.schedule(function() done = true end)
  check(vim.wait(2000, function() return done end, 5), "scheduled theme updates should finish")
end
local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
local function hex(value) return tonumber(value:sub(2), 16) end
local path = assert(vim.g.theme_test_state_path, "runner must isolate theme persistence")

check(vim.g.colors_name == "onedark", "a fresh startup should retain OneDark")
check(package.loaded.tokyonight == nil and package.loaded.catppuccin == nil, "inactive providers stay unconfigured")
local original = theme.current()
local one = theme.palette()
check(one.bg == "#20242A" and one.panel == "#262A31" and one.border == "#3B4048", "preserve OneDark palette")
check(hl("Normal").bg == hex(one.bg) and hl("String").fg == hex(one.green), "preserve OneDark syntax")
check(not hl("Search").bold and not hl("TreesitterContextBottom").underline, "preserve actual OneDark styling")
local lazy_before = {}
for _, name in ipairs({ "blink.cmp", "bufferline", "diffview", "overseer" }) do
  lazy_before[name] = package.loaded[name] ~= nil
end

for _, name in ipairs(require("core.theme.providers").names) do
  check(theme.apply(name), "load " .. name)
  flush()
  local p = theme.palette()
  check(vim.g.colors_name == name, "selected scheme " .. name)
  check(hl("Normal").bg == hex(p.bg), "native and shared background agree: " .. name)
  for _, group in ipairs({
    "FloatBorder",
    "SnacksInputBorder",
    "SnacksPickerBorder",
    "SnacksPickerInputBorder",
    "BlinkCmpMenuBorder",
  }) do
    check(hl(group).fg == hex(p.border), group .. " follows " .. name)
  end
  for _, group in ipairs({ "NormalFloat", "BlinkCmpMenu", "BlinkCmpDoc" }) do
    check(hl(group).bg == hex(p.panel), group .. " panel follows " .. name)
  end
  for _, group in ipairs({ "SnacksInputNormal", "SnacksPicker", "SnacksPickerInput", "SnacksPickerBox" }) do
    check(hl(group).bg == hex(p.bg), group .. " surface follows " .. name)
  end
  check(hl("lualine_c_normal").bg == hex(p.bg), "lualine rebuilds for " .. name)
  check(hl("WinbarPath").fg == hex(p.muted), "winbar follows " .. name)
  if name ~= "onedark" then
    check(palette_util.contrast(p.selected_fg, p.selected_bg) >= 4.5, "readable selection: " .. name)
    check(palette_util.contrast(p.search_fg, p.search_bg) >= 4.5, "readable search: " .. name)
  end
end
for name, loaded in pairs(lazy_before) do
  check((package.loaded[name] ~= nil) == loaded, "switching must not eagerly load " .. name)
end
check(state.read(path) == nil, "session switches must not write preferences")

check(theme.apply("catppuccin-latte"), "load light theme before lazy UI")
require("plugins.bufferline")
flush()
check(hl("BufferLineBufferSelected").bg == hex(theme.palette().bg), "late Bufferline uses active palette")
local events = 0
local event_id = vim.api.nvim_create_autocmd("ColorScheme", { callback = function() events = events + 1 end })
vim.cmd.colorscheme("tokyonight-night")
check(hl("UiBorder").fg == hex(theme.palette().border), "native command publishes colors immediately")
flush()
check(hl("BufferLineSeparatorSelected").fg == hex(theme.palette().border), "native Bufferline refresh")
check(hl("lualine_c_normal").bg == hex(theme.palette().bg), "native lualine refresh")
check(events == 1, "shared refresh must not recursively emit ColorScheme")
vim.api.nvim_del_autocmd(event_id)
check(state.read(path) == nil, "native command stays session-only")

check(theme.apply("habamax", { background = "dark" }), "generic built-in theme")
flush()
local generic = theme.palette()
check(generic.bg == string.format("#%06x", hl("Normal").bg), "generic palette uses native Normal")
check(generic.border ~= one.border, "generic border is not stale OneDark")
check(theme.apply("onedark"), "roundtrip to OneDark")
check(vim.deep_equal(theme.palette(), one), "OneDark exact palette roundtrip")
check(theme.apply("habamax", { background = "dark" }), "roundtrip to generic")
check(vim.deep_equal(theme.palette(), generic), "generic palette has no overlay feedback")
check(theme.apply("peachpuff"), "generic light theme")
flush()
check(vim.o.background == "light", "generic theme retains native background policy")
check(hl("SnacksPicker").bg == hex(theme.palette().bg), "generic light picker follows native surface")
vim.api.nvim_set_hl(0, "ThemeTestLinked", { fg = "#123456", bg = "#abcdef", reverse = true })
vim.api.nvim_set_hl(0, "ThemeTestAlias", { link = "ThemeTestLinked" })
check(palette_util.color("ThemeTestAlias", "fg", "#000000") == "#abcdef", "resolve linked/reverse native colors")
check(palette_util.color("__theme_missing_group__", "fg", "#123456") == "#123456", "missing highlights use fallback")
check(theme.apply("onedark"), "restore baseline")

check(theme.apply("code-2026-dark"), "legacy saved 2026 name loads the installed colorscheme")
flush()
check(vim.g.colors_name == "code-2026-dark", "2026 provider retains its native name")
check(theme.current().colorscheme == "dark-2026", "current selection uses the loadable 2026 name")
check(hl("LspInlayHint").fg == hex("#969696"), "2026 inlay hint foreground")
check(hl("LspInlayHint").bg == hex("#151E22"), "2026 inlay hint background")
local dark_preview = theme.begin_preview()
dark_preview.preview("onedark")
flush()
dark_preview.cancel()
flush()
check(vim.g.colors_name == "code-2026-dark", "cancel restores a theme with a different native name")
check(not theme.apply("__missing_theme__", { quiet = true }), "failed switch from 2026 is rejected")
flush()
check(vim.g.colors_name == "code-2026-dark", "failed switch restores the 2026 theme")
check(state.read(path) == nil, "2026 preview and rollback do not persist")
check(theme.apply("onedark"), "restore baseline after 2026 roundtrip")

local preview = theme.begin_preview()
preview.preview("catppuccin-latte")
preview.preview("tokyonight-day")
flush()
check(vim.g.colors_name == "tokyonight-day", "latest rapid preview wins")
check(state.read(path) == nil, "preview must not persist")
preview.preview("catppuccin-mocha")
preview.cancel()
flush()
check(vim.deep_equal(theme.current(), original), "cancel restores name/background and invalidates queued preview")
preview.preview("tokyonight-day")
flush()
check(vim.g.colors_name == "onedark", "closed transaction callbacks cannot change theme")

preview = theme.begin_preview()
preview.preview("tokyonight-day")
check(preview.confirm("catppuccin-latte"), "confirmation applies and persists chosen item")
preview.cancel()
flush()
check(vim.g.colors_name == "catppuccin-latte", "close does not undo confirmation")
check(vim.deep_equal(state.read(path), theme.current()), "confirmed preference stores version/name/background")
local saved = state.read(path)
check(not theme.apply("__missing_theme__", { save = true, quiet = true }), "missing theme should fail")
check(vim.g.colors_name == saved.colorscheme, "failed switch restores appearance")
check(vim.deep_equal(state.read(path), saved), "failed switch must not replace preference")

-- A provider that changes highlights before throwing must roll back as well.
local fixture = vim.fn.tempname()
vim.fn.mkdir(vim.fs.joinpath(fixture, "colors"), "p")
vim.fn.writefile({
  'vim.api.nvim_set_hl(0, "Normal", { bg = "#ff0000" })',
  'vim.g.colors_name = "theme-test-broken"',
  'error("intentional provider failure")',
}, vim.fs.joinpath(fixture, "colors", "theme-test-broken.lua"))
vim.opt.runtimepath:prepend(fixture)
check(not theme.apply("theme-test-broken", { save = true, quiet = true }), "partially applied provider fails")
flush()
check(vim.deep_equal(theme.current(), saved), "partial failure restores name and background")
check(hl("Normal").bg == hex(theme.palette().bg), "partial failure restores native highlights")
check(vim.deep_equal(state.read(path), saved), "partial failure leaves state intact")
vim.opt.runtimepath:remove(fixture)
vim.fn.delete(fixture, "rf")

local older = theme.begin_preview()
older.preview("onedark")
local newer = theme.begin_preview()
newer.preview("tokyonight-day")
flush()
older.cancel()
check(vim.g.colors_name == "tokyonight-day", "older transaction cannot undo newer preview")
newer.cancel()
flush()
check(vim.g.colors_name == saved.colorscheme, "new transaction restores original confirmed theme")

-- Exercise supported Snacks callbacks with the real picker, including its preview window.
local picker = theme.picker()
check(vim.wait(3000, function() return picker:current() ~= nil end, 10), "real theme picker populates")
flush()
check(vim.g.colors_name == saved.colorscheme, "picker opens on the current theme")
check(
  vim.tbl_contains(picker.opts.win.input.keys["<Esc>"].mode, "i"),
  "Escape cancels directly from picker insert mode"
)
picker.opts.on_change(picker, { text = "tokyonight-day" })
flush()
picker:close()
flush()
check(vim.g.colors_name == saved.colorscheme, "real Snacks close restores original")
picker = theme.picker()
check(vim.wait(3000, function() return picker:current() ~= nil end, 10), "second picker populates")
picker.opts.confirm(picker, { text = "tokyonight-night" })
flush()
check(picker.closed and vim.g.colors_name == "tokyonight-night", "real Snacks confirm survives close")

vim.cmd("Theme onedark")
flush()
check(state.read(path).colorscheme == "onedark", ":Theme name confirms globally")
check(vim.tbl_contains(theme.names(), "catppuccin-mocha"), "explicit variants available")
check(not vim.tbl_contains(theme.names(), "catppuccin"), "canonical picker names avoid duplicate aliases")
check(theme.apply("tokyonight"), "family alias supported")
check(vim.g.colors_name == "tokyonight-moon", "alias has deterministic default")

local malformed = vim.fn.tempname()
vim.fn.writefile({ "not json" }, malformed)
local value, err = state.read(malformed)
check(not value and err ~= nil, "malformed state rejected")
check(not state.valid({ version = 2, colorscheme = "onedark", background = "dark" }), "unknown schema rejected")
check(not state.valid({ version = 1, colorscheme = "x | quit", background = "dark" }), "unsafe names rejected")
local directory = vim.fn.tempname()
vim.fn.mkdir(directory)
local ok = state.write(directory, original)
check(not ok, "atomic replacement failure is reported")
check(vim.fn.isdirectory(directory) == 1, "failed write preserves target")

-- A fresh process reads the saved preference; startup never overwrites corrupt state.
local function restart(expected)
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-n",
      "-i",
      "NONE",
      "--cmd",
      "set rtp^=.",
      "--cmd",
      "let g:theme_test_state_path=" .. vim.fn.string(path),
      "+lua assert(vim.g.colors_name == " .. string.format("%q", expected) .. ")",
      "+qa",
    }, { text = true })
    :wait(10000)
  check(result.code == 0 and not result.stderr:find("Error"), "restart restores " .. expected .. ": " .. result.stderr)
end
check(
  state.write(path, { version = 1, colorscheme = "catppuccin-latte", background = "light" }),
  "save light preference"
)
restart("catppuccin-latte")
check(theme.apply("dark-2026", { save = true }), "save 2026 selection")
check(state.read(path).colorscheme == "dark-2026", "persist the loadable name rather than the native name")
restart("code-2026-dark")
check(
  state.write(path, { version = 1, colorscheme = "code-2026-dark", background = "dark" }),
  "save legacy 2026 preference"
)
restart("code-2026-dark")
check(state.read(path).colorscheme == "code-2026-dark", "startup reads legacy names without rewriting state")
vim.fn.writefile({ "invalid" }, path)
restart("onedark")
check(vim.fn.readfile(path)[1] == "invalid", "fallback does not rewrite invalid state")
check(
  state.write(path, { version = 1, colorscheme = "__missing_theme__", background = "dark" }),
  "save unavailable fixture"
)
restart("onedark")
local fallback = vim
  .system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-n",
    "-i",
    "NONE",
    "--cmd",
    "set rtp^=" .. vim.fn.fnameescape(vim.fn.stdpath("config")),
    "+lua require('core.theme').setup({state_path="
      .. string.format("%q", path)
      .. "}); assert(vim.g.colors_name == 'default')",
    "+qa",
  }, { text = true })
  :wait(10000)
check(fallback.code == 0 and not fallback.stderr:find("Error"), "unavailable OneDark falls back to native default")
vim.fn.delete(path)
vim.fn.delete(malformed)
vim.fn.delete(directory, "d")
theme.apply("onedark")
flush()
print(("Theme system test passed: %d assertions"):format(assertions))
