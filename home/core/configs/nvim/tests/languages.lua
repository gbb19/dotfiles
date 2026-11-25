local languages = require("languages")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local function sorted(values)
  local result = vim.deepcopy(values)
  table.sort(result)
  return result
end

local function check_set(actual, expected, label) check(vim.deep_equal(sorted(actual), sorted(expected)), label) end

local function check_unique(values, label)
  local unique = vim.list.unique(vim.deepcopy(values))
  check(#values == #unique and vim.deep_equal(values, unique), label)
end

check_unique(languages.lsp_servers, "enabled LSP servers should be deduplicated")
check_unique(languages.mason_servers, "Mason servers should be deduplicated")
check_unique(languages.dap_servers, "DAP packages should be deduplicated")
check_unique(languages.required_treesitter_parsers, "required Treesitter parsers should be deduplicated")
check_unique(languages.treesitter_parsers, "Treesitter parsers should be deduplicated")

check_set(languages.lsp_servers, {
  "basedpyright",
  "codebook",
  "emmet_ls",
  "eslint",
  "gopls",
  "jsonls",
  "lua_ls",
  "oxlint",
  "ruff",
  "rust_analyzer",
  "tsc",
  "vtsls",
}, "enabled LSP server aggregate changed")
check_set(languages.mason_servers, {
  "basedpyright",
  "emmet_ls",
  "eslint",
  "gopls",
  "graphql",
  "jsonls",
  "lua_ls",
  "oxlint",
  "postgres_lsp",
  "ruff",
  "rust_analyzer",
  "tailwindcss",
  "tsc",
  "vtsls",
}, "Mason server aggregate changed")
check_set(languages.dap_servers, { "js-debug-adapter" }, "DAP aggregate changed")
check_set(languages.treesitter_parsers, {
  "css",
  "go",
  "gomod",
  "gowork",
  "gosum",
  "graphql",
  "html",
  "json",
  "javascript",
  "lua",
  "markdown",
  "markdown_inline",
  "python",
  "regex",
  "rust",
  "scss",
  "sql",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
}, "Treesitter parser aggregate changed")
check_set(languages.required_treesitter_parsers, { "regex" }, "editor-required Treesitter parser registry changed")

check(languages.formatter_owners.css == "web", "CSS formatter should be owned by web")
check(languages.formatter_owners.scss == "web", "SCSS formatter should be owned by web")
check(languages.formatter_owners.html == "web", "HTML formatter should be owned by web")
check(languages.formatter_owners.json == "json", "JSON formatter should be owned by json")
check(languages.formatter_owners.jsonc == "json", "JSONC formatter should be owned by json")
check(languages.formatter_owners.markdown == "markdown", "Markdown formatter should be owned by markdown")
check(languages.formatter_owners.javascript == "typescript", "JavaScript formatter should be owned by typescript")
check(languages.formatter_owners.typescript == "typescript", "TypeScript formatter should be owned by typescript")
check(languages.formatter_owners.hurl == "hurl", "Hurl formatter should be owned by hurl")
for filetype, owner in pairs(languages.formatter_owners) do
  check(type(require("languages." .. owner)) == "table", "formatter owner should be a language module: " .. filetype)
end
for filetype in pairs(languages.formatters) do
  check(languages.formatter_owners[filetype] ~= nil, "formatter should have exactly one owner: " .. filetype)
end

local function formatter_for(filetype, path)
  local bufnr = vim.api.nvim_create_buf(false, true)
  if path then vim.api.nvim_buf_set_name(bufnr, path) end
  vim.bo[bufnr].filetype = filetype
  local formatter = languages.formatters[filetype](bufnr)
  vim.api.nvim_buf_delete(bufnr, { force = true })
  return formatter
end

local original_project_formatters = vim.g.project_formatters
local original_project_formatter = vim.g.project_formatter
vim.g.project_formatters = nil
vim.g.project_formatter = nil

for _, config_name in ipairs({ ".oxfmtrc.json", ".oxfmtrc.jsonc", "oxfmt.config.ts", "oxfmt.config.mts" }) do
  local root = vim.fn.tempname()
  local source_dir = vim.fs.joinpath(root, "packages", "app", "src")
  vim.fn.mkdir(source_dir, "p")
  vim.fn.writefile({ "{}" }, vim.fs.joinpath(root, config_name))
  local formatter = formatter_for("typescript", vim.fs.joinpath(source_dir, "app.ts"))
  check(type(formatter) == "table" and formatter[1] == "oxfmt", "TypeScript should detect Oxfmt config " .. config_name)
  vim.fn.delete(root, "rf")
end

for _, config_name in ipairs({ ".oxlintrc.json", "oxlint.json" }) do
  local root = vim.fn.tempname()
  local source_dir = vim.fs.joinpath(root, "src")
  vim.fn.mkdir(source_dir, "p")
  vim.fn.writefile({ "{}" }, vim.fs.joinpath(root, config_name))
  local formatter = formatter_for("typescript", vim.fs.joinpath(source_dir, "app.ts"))
  check(
    vim.deep_equal(formatter, { "prettierd", "prettier", stop_after_first = true }),
    "Oxlint config " .. config_name .. " must not select Oxfmt"
  )
  vim.fn.delete(root, "rf")
end

local frontend_overrides = {
  { filetype = "javascript", formatter = "js-formatter", path = "app.js" },
  { filetype = "javascriptreact", formatter = "jsx-formatter", path = "app.jsx" },
  { filetype = "typescript", formatter = "ts-formatter", path = "app.ts" },
  { filetype = "typescriptreact", formatter = "tsx-formatter", path = "app.tsx" },
}
local frontend_formatter_overrides = {}
for _, override in ipairs(frontend_overrides) do
  frontend_formatter_overrides[override.filetype] = override.formatter
end
vim.g.project_formatters = frontend_formatter_overrides
for _, override in ipairs(frontend_overrides) do
  check(
    vim.deep_equal(formatter_for(override.filetype), { override.formatter }),
    override.filetype .. " project formatter override should apply to an unnamed buffer"
  )
end
local override_root = vim.fn.tempname()
local override_source_dir = vim.fs.joinpath(override_root, "src")
vim.fn.mkdir(override_source_dir, "p")
vim.fn.writefile({ "{}" }, vim.fs.joinpath(override_root, ".oxfmtrc.json"))
for _, override in ipairs(frontend_overrides) do
  check(
    vim.deep_equal(
      formatter_for(override.filetype, vim.fs.joinpath(override_source_dir, override.path)),
      { override.formatter }
    ),
    override.filetype .. " should use its actual filetype-specific override when Oxfmt config is present"
  )
end
vim.fn.delete(override_root, "rf")
vim.g.project_formatters = nil
vim.g.project_formatter = "global-formatter"
check(
  vim.deep_equal(formatter_for("typescript"), { "global-formatter" }),
  "Global project formatter override should remain in effect for unnamed buffers"
)
vim.g.project_formatters = original_project_formatters
vim.g.project_formatter = original_project_formatter

local autoformat = require("core.autoformat")
local toggle_buf = vim.api.nvim_create_buf(false, true)
local untouched_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(toggle_buf)
local original_disable_autoformat = vim.g.disable_autoformat
vim.g.disable_autoformat = nil
vim.b[toggle_buf].disable_autoformat = false
vim.b[untouched_buf].disable_autoformat = false
local notify = require("core.notify")
local original_notify = notify.notify
local notifications = {}
notify.notify = function(key, detail, opts)
  notifications[#notifications + 1] = { key = key, detail = detail, opts = opts }
end

autoformat.toggle_buffer(toggle_buf)
check(vim.b[toggle_buf].disable_autoformat == true, "buffer toggle should disable format on save for this buffer")
check(not autoformat.is_enabled(toggle_buf), "disabled buffer should have effective format on save OFF")
check(
  vim.b[untouched_buf].disable_autoformat == false and autoformat.is_enabled(untouched_buf),
  "buffer toggle should leave a second buffer's setting and effective format state unchanged"
)
autoformat.toggle_buffer(toggle_buf)
check(
  vim.b[toggle_buf].disable_autoformat == false,
  "second buffer toggle should enable format on save for this buffer"
)
check(autoformat.is_enabled(toggle_buf), "enabled trusted buffer should have effective format on save ON")

autoformat.toggle_global()
check(vim.g.disable_autoformat == true, "global toggle should set disable_autoformat")
check(not autoformat.is_enabled(toggle_buf), "global disable should turn effective format on save OFF")
check(
  notifications[#notifications].detail:find("disabled globally", 1, true) ~= nil
    and notifications[#notifications].detail:find("Effective state for current buffer: OFF", 1, true) ~= nil,
  "global-off feedback should report global disabled and effective OFF when the buffer itself is enabled"
)

vim.b[toggle_buf].disable_autoformat = true
autoformat.toggle_global()
check(vim.g.disable_autoformat == false, "second global toggle should enable the global format-on-save flag")
check(
  not autoformat.is_enabled(toggle_buf),
  "buffer disable should keep effective format on save OFF after global enable"
)
check(
  notifications[#notifications].detail:find("enabled globally", 1, true) ~= nil
    and notifications[#notifications].detail:find("buffer toggle is disabled", 1, true) ~= nil,
  "global-on feedback should explain when the current buffer remains effectively disabled"
)

vim.g.disable_autoformat = false
vim.b[toggle_buf].disable_autoformat = false
vim.b[toggle_buf].workspace_security_git_editor_artifact = true
check(not autoformat.is_enabled(toggle_buf), "git editor artifacts must remain protected from autoformat")
autoformat.toggle_buffer(toggle_buf)
check(
  vim.b[toggle_buf].disable_autoformat == false and notifications[#notifications].key == "format_on_save_toggle_blocked",
  "buffer toggle must not clear or override a protected git editor artifact's format guard"
)
vim.b[toggle_buf].workspace_security_git_editor_artifact = nil
vim.b[toggle_buf].workspace_security_quarantined = true
check(not autoformat.is_enabled(toggle_buf), "quarantined buffers must remain protected from autoformat")
vim.b[toggle_buf].workspace_security_quarantined = nil

local security = require("core.workspace_security")
local original_is_safe = security.is_safe
security.is_safe = function() return true end
check(not autoformat.is_enabled(toggle_buf), "Workspace Safe Mode must keep effective format on save OFF")
security.is_safe = original_is_safe

local commands = vim.api.nvim_get_commands({})
check(commands.FormatToggle ~= nil, ":FormatToggle should be registered")
check(commands.FormatToggleGlobal ~= nil, ":FormatToggleGlobal should be registered")
local format_keymaps = vim.api.nvim_get_keymap("n")
check(
  vim.iter(format_keymaps):any(function(map) return map.desc == "Toggle Format on Save (Buffer)" end),
  "buffer format-on-save keymap should be discoverable by description"
)
check(
  vim.iter(format_keymaps):any(function(map) return map.desc == "Toggle Format on Save (Global)" end),
  "global format-on-save keymap should be discoverable by description"
)

notify.notify = original_notify
vim.api.nvim_buf_delete(toggle_buf, { force = true })
vim.api.nvim_buf_delete(untouched_buf, { force = true })
vim.g.disable_autoformat = original_disable_autoformat

check(not vim.tbl_contains(languages.lsp_servers, "tailwindcss"), "Tailwind LSP should remain opt-in")
check(vim.tbl_contains(languages.mason_servers, "tailwindcss"), "Tailwind Mason package should remain available")

local web, web_target = languages.targeted({ "web" })
check(web ~= nil and web_target == nil, "web should be a valid targeted install")
if web then
  check_set(web.servers, { "emmet_ls" }, "targeted web servers changed")
  check_set(web.daps, {}, "targeted web DAP packages changed")
  check_set(web.parsers, { "css", "html", "scss" }, "targeted web parsers changed")
end

local tailwind = languages.targeted({ "tailwind" })
check(tailwind ~= nil, "tailwind should remain a valid targeted install")
if tailwind then check_set(tailwind.parsers, {}, "Tailwind should not own the CSS parser") end

local typescript = languages.targeted({ "typescript" })
check(typescript ~= nil, "typescript should remain a valid targeted install")
if typescript then
  check_set(typescript.servers, { "tsc", "vtsls", "eslint", "oxlint" }, "targeted TypeScript servers changed")
  check_set(typescript.daps, { "js-debug-adapter" }, "targeted TypeScript DAP packages changed")
  check_set(typescript.parsers, { "typescript", "tsx", "javascript" }, "targeted TypeScript parsers changed")
end

local repeated, repeated_target = languages.targeted({ "typescript", "typescript" })
check(repeated ~= nil and repeated_target == nil, "repeated targeted languages should remain valid")
if repeated then
  check_unique(repeated.servers, "targeted LSP servers should be deduplicated")
  check_unique(repeated.daps, "targeted DAP packages should be deduplicated")
  check_unique(repeated.parsers, "targeted Treesitter parsers should be deduplicated")
end

if #failures > 0 then
  io.stderr:write("Language registry test failed:\n- " .. table.concat(failures, "\n- ") .. "\n")
  vim.cmd("cquit 1")
end

print(("Language registry test passed: %d assertions"):format(assertions))
