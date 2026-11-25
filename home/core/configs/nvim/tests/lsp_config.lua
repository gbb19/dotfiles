local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local lsp_path = require("plugins.lsp.path")
check(
  lsp_path.prepend("C:\\nvim-data\\mason\\bin", "C:\\Windows\\System32", "\\")
    == "C:\\nvim-data\\mason\\bin;C:\\Windows\\System32",
  "Mason should use the Windows PATH separator"
)
check(
  lsp_path.prepend("/tmp/nvim/mason/bin", "/usr/bin", "/") == "/tmp/nvim/mason/bin:/usr/bin",
  "Mason should retain the POSIX PATH separator"
)
check(lsp_path.prepend("/only", "", "/") == "/only", "Mason should not append a separator to an empty PATH")

local ok, error_message = pcall(require, "plugins.lsp")
if not ok then
  io.stderr:write("LSP configuration failed to load: " .. tostring(error_message) .. "\n")
  vim.cmd("cquit 1")
end

local attach = require("plugins.lsp.attach")
local lsp_picker = require("plugins.lsp.picker")
local picker_format = require("plugins.snacks.format")
local picker_calls = {}
local picker_methods = {
  definitions = "lsp_definitions",
  references = "lsp_references",
  implementations = "lsp_implementations",
  qflist = "qflist",
}
local original_picker_methods = {}
for wrapper, method in pairs(picker_methods) do
  original_picker_methods[method] = Snacks.picker[method]
  Snacks.picker[method] = function(opts) picker_calls[wrapper] = opts end
  lsp_picker[wrapper]()
end
for _, method in pairs(picker_methods) do
  Snacks.picker[method] = original_picker_methods[method]
end

local original_columns = vim.o.columns
vim.o.columns = 160
for name, opts in pairs(picker_calls) do
  check(opts.format == picker_format.fixed_location_file, name .. " should use the shared location formatter")
  check(opts.layout.preset() == "wide_default", name .. " should use the wide horizontal picker layout")
end
vim.o.columns = 100
check(
  picker_calls.definitions.layout.preset() == "wide_vertical",
  "LSP location pickers should use the shared narrow-screen vertical layout"
)
vim.o.columns = original_columns

local original_file_format = Snacks.picker.format.file
Snacks.picker.format.file = function()
  return {
    { "", resolve = function() return { { "src/example.lua" } } end },
    { ":4:9 " },
    { col = 7, end_col = 12, hl_group = "@keyword.lua", priority = 100 },
    { "  local target = value" },
    { " " },
  }
end
local formatted_location = picker_format.fixed_location_file({
  line = "  local target = value",
  pos = { 4, 8 },
  end_pos = { 4, 14 },
}, {})
Snacks.picker.format.file = original_file_format
formatted_location = Snacks.picker.highlight.resolve(formatted_location, 160)
local formatted_text, formatted_marks = Snacks.picker.highlight.to_text(formatted_location)
local range_mark = vim.iter(formatted_marks):find(function(part) return part.hl_group == "SnacksPickerMatch" end)
local syntax_mark = vim.iter(formatted_marks):find(function(part) return part.hl_group == "@keyword.lua" end)
check(
  range_mark and formatted_text:sub(range_mark.col + 1, range_mark.end_col) == "target",
  "LSP picker rows should highlight only the source range"
)
check(
  syntax_mark and formatted_text:sub(syntax_mark.col + 1, syntax_mark.end_col) == "local",
  "resolving the picker path should preserve syntax-highlight offsets"
)

local original_inlay_enable = vim.lsp.inlay_hint.enable
local original_defer_fn = vim.defer_fn
local enable_calls = {}
vim.defer_fn = function(callback) callback() end
vim.lsp.inlay_hint.enable = function(enabled, filter)
  enable_calls[#enable_calls + 1] = { enabled = enabled, bufnr = filter.bufnr }
end

local current_buf = vim.api.nvim_get_current_buf()
attach.enable_inlay_hints({ name = "lua_ls" }, current_buf)
check(
  #enable_calls == 1 and enable_calls[1].enabled and enable_calls[1].bufnr == current_buf,
  "LSP inlay hints should enable immediately"
)

local guarded_calls = 0
local guarded_handler = attach.valid_buffer_handler(function()
  guarded_calls = guarded_calls + 1
  return "handled"
end)
local deleted_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_delete(deleted_buf, { force = true })
local invalid_result = guarded_handler(nil, {}, { bufnr = deleted_buf }, {})
check(invalid_result == nil and guarded_calls == 0, "late LSP responses should ignore deleted buffers")
local original_get_client_by_id = vim.lsp.get_client_by_id
vim.lsp.get_client_by_id = function() return { offset_encoding = "utf-8" } end
local global_handler_ok = pcall(
  vim.lsp.handlers["textDocument/documentHighlight"],
  nil,
  { { range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 1 } } } },
  { bufnr = deleted_buf, client_id = 1 },
  {}
)
vim.lsp.get_client_by_id = original_get_client_by_id
check(global_handler_ok, "the installed documentHighlight handler should drop responses for deleted buffers")
local valid_result = guarded_handler(nil, {}, { bufnr = current_buf }, {})
check(valid_result == "handled" and guarded_calls == 1, "valid LSP responses should still reach their handler")

vim.lsp.inlay_hint.enable = original_inlay_enable
vim.defer_fn = original_defer_fn

local function keymap(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == lhs then return map end
  end
end

for lhs, description in pairs({
  ["[d"] = "Go to Previous Diagnostic",
  ["]d"] = "Go to Next Diagnostic",
  ["[e"] = "Go to Previous Error",
  ["]e"] = "Go to Next Error",
  [" cy"] = "Copy / Yank Diagnostic Message",
}) do
  local map = keymap(lhs)
  check(map and map.desc == description, "LSP diagnostic keymap changed: " .. lhs)
end

local languages = require("languages")
for _, server in ipairs(languages.lsp_servers) do
  check(vim.lsp.config[server] ~= nil, "LSP server config missing: " .. server)
end

local lua_ls_settings = require("plugins.lsp.servers.lua_ls").settings.Lua
check(lua_ls_settings.runtime.version == "LuaJIT", "LuaLS should use the LuaJIT runtime")
check(lua_ls_settings.workspace.checkThirdParty == false, "LuaLS should disable third-party workspace checks")
check(lua_ls_settings.telemetry.enable == false, "LuaLS telemetry should remain disabled")
check(lua_ls_settings.hint.enable == true, "LuaLS inlay hints should remain enabled")
check(
  not (lua_ls_settings.diagnostics and lua_ls_settings.diagnostics.globals),
  "LuaLS should rely on Neovim runtime types instead of a hard-coded vim diagnostic"
)

local tsc = require("plugins.lsp.servers.tsc")
check(vim.lsp.is_enabled("tsc"), "native TypeScript LSP should be enabled")
local vtsls_config = vim.lsp.config.vtsls
check(vtsls_config.settings.vtsls.autoUseWorkspaceTsdk == true, "vtsls should use the workspace TypeScript SDK")
for _, language in ipairs({ "typescript", "javascript" }) do
  check(
    vtsls_config.settings[language].inlayHints.variableTypes.suppressWhenTypeMatchesName == false,
    "vtsls should keep variable hints whose type matches the " .. language .. " variable name"
  )
end
check(vim.fn.exists(":TypeScriptLspSelect") == 2, "TypeScript LSP selection should be available")
local tsc_root = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(tsc_root, "p")
vim.fn.writefile({ "{}" }, vim.fs.joinpath(tsc_root, "package-lock.json"))
local tsc_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(tsc_buf, vim.fs.joinpath(tsc_root, "index.ts"))
local tsc_config = vim.lsp.config.tsc
local project_compiler = vim.fs.joinpath(tsc_root, "node_modules/.bin", "tsc")
local executable, system, rpc_start = vim.fn.executable, vim.system, vim.lsp.rpc.start
local command
local resolved, resolve_error = pcall(function()
  vim.fn.executable = function(binary) return binary == project_compiler and 1 or 0 end
  vim.system = function() return { wait = function() return { code = 0, stdout = "Version 7.0.2" } end } end
  vim.lsp.rpc.start = function(argv) command = argv end
  tsc_config.root_dir(tsc_buf, function(root)
    check(root == tsc_root, "tsc should resolve the package lock as its workspace root")
    tsc_config.cmd({}, { root_dir = root })
  end)
  vtsls_config.root_dir(tsc_buf, function() check(false, "vtsls should skip the native TypeScript workspace") end)
end)
vim.fn.executable, vim.system, vim.lsp.rpc.start = executable, system, rpc_start
vim.api.nvim_buf_delete(tsc_buf, { force = true })
vim.fn.delete(tsc_root, "rf")
if not resolved then error(resolve_error) end
check(vim.deep_equal(command, { project_compiler, "--lsp", "--stdio" }), "tsc should start the project compiler")

local legacy_root = vim.fs.normalize(vim.fn.tempname())
local legacy_sdk = vim.fs.joinpath(legacy_root, "node_modules/typescript")
vim.fn.mkdir(vim.fs.joinpath(legacy_sdk, "lib"), "p")
vim.fn.writefile({ "{}" }, vim.fs.joinpath(legacy_root, "pnpm-lock.yaml"))
vim.fn.writefile({ '{"version": "6.0.3"}' }, vim.fs.joinpath(legacy_sdk, "package.json"))
vim.fn.writefile({ "" }, vim.fs.joinpath(legacy_sdk, "lib/tsserver.js"))
local legacy_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(legacy_buf, vim.fs.joinpath(legacy_root, "index.ts"))
local selected_root
vtsls_config.root_dir(legacy_buf, function(root) selected_root = root end)
check(selected_root == legacy_root, "vtsls should select the legacy workspace SDK")
tsc_config.root_dir(legacy_buf, function() check(false, "tsc should skip the legacy TypeScript workspace") end)
vim.api.nvim_buf_delete(legacy_buf, { force = true })
vim.fn.delete(legacy_root, "rf")

local hints = vim.lsp.config.tsc.settings["js/ts"].inlayHints
check(hints.parameterNames.enabled == "all", "tsc should show all parameter name hints")
check(
  hints.parameterNames.suppressWhenArgumentMatchesName == false,
  "tsc should show parameter hints when argument and parameter names match"
)
check(hints.parameterTypes.enabled == true, "tsc should show parameter type hints")
check(hints.variableTypes.enabled == true, "tsc should show variable type hints")
check(hints.propertyDeclarationTypes.enabled == true, "tsc should show property declaration type hints")
check(hints.functionLikeReturnTypes.enabled == true, "tsc should show function return type hints")
check(hints.enumMemberValues.enabled == true, "tsc should show enum value hints")

local inlay_hint_method = "textDocument/inlayHint"
local original_inlay_handler = vim.lsp.handlers[inlay_hint_method]
local forwarded_hints
vim.lsp.handlers[inlay_hint_method] = function(_, result)
  forwarded_hints = result
  return "handled"
end
local type_hint_kind = 1
local parameter_hint_kind = 2
local structural_label_parts = {
  { value = ": " },
  { value = "{ foo: string; bar: number }" },
}
local parameter_part = { value = "options", tooltip = "Parameter", location = { uri = "file:///index.ts" } }
local inlay_hints = {
  { kind = type_hint_kind, label = ": { foo: string; bar: number }" },
  { kind = type_hint_kind, label = structural_label_parts },
  { kind = type_hint_kind, label = ": { nested: { value: number }; state: '}' } | undefined" },
  { kind = type_hint_kind, label = ": { id: string } & Tagged" },
  { kind = type_hint_kind, label = ": never[] | { structure: { value: string } }" },
  { kind = type_hint_kind, label = ": { left: string } | never[] | { right: number } & Tagged" },
  { kind = type_hint_kind, label = ": KitWorkOrderCommand" },
  { kind = parameter_hint_kind, label = ": { parameter: string }" },
  { kind = type_hint_kind, label = ": () => () => { nested: { value: string } }" },
  { kind = type_hint_kind, label = ": Promise<Result | { nested: { value: string } }[]>" },
  { kind = type_hint_kind, label = ": ({ value }: { value: string }) => { count: number }" },
  { kind = type_hint_kind, label = ": '{ keep literal }' | { remove: string }" },
  {
    kind = type_hint_kind,
    label = { { value = ": (" }, parameter_part, { value = ": Config) => { result: string } | undefined" } },
  },
}
local inlay_result = tsc.handlers[inlay_hint_method](nil, inlay_hints, {}, {})
vim.lsp.handlers[inlay_hint_method] = original_inlay_handler
local function hint_text(hint)
  if type(hint.label) == "string" then return hint.label end
  return table.concat(vim.tbl_map(function(part) return part.value end, hint.label))
end
check(inlay_result == "handled" and forwarded_hints == inlay_hints, "tsc should forward filtered inlay hints")
check(inlay_hints[1].label == ": {...}", "tsc should collapse string structural type hints")
check(hint_text(inlay_hints[2]) == ": {...}", "tsc should collapse multipart structural type hints")
check(
  inlay_hints[3].label == ": {...} | undefined",
  "tsc should retain union suffixes after nested structural types"
)
check(inlay_hints[4].label == ": {...} & Tagged", "tsc should retain intersection suffixes")
check(
  inlay_hints[5].label == ": never[] | {...}",
  "tsc should collapse a structural type after another union member"
)
check(
  inlay_hints[6].label == ": {...} | never[] | {...} & Tagged",
  "tsc should collapse every structural union and intersection member"
)
check(inlay_hints[7].label == ": KitWorkOrderCommand", "tsc should preserve named type hints")
check(inlay_hints[8].label == ": { parameter: string }", "tsc should preserve non-type hints")
check(hint_text(inlay_hints[9]) == ": () => () => {...}", "function return types should be shortened")
check(hint_text(inlay_hints[10]) == ": Promise<Result | {...}[]>", "generic type arguments should be shortened")
check(hint_text(inlay_hints[11]) == ": ({ value }: {...}) => {...}", "destructured parameter names should stay intact")
check(hint_text(inlay_hints[12]) == ": '{ keep literal }' | {...}", "braces in string literal types should stay intact")
check(hint_text(inlay_hints[13]) == ": (options: Config) => {...} | undefined", "multipart function hints should shorten")
check(vim.deep_equal(inlay_hints[13].label[2], parameter_part), "visible label parts should retain hover text and links")
check(
  vtsls_config.handlers[inlay_hint_method] == tsc.handlers[inlay_hint_method],
  "vtsls and tsc should share the TypeScript hint shortening"
)
check(
  vim.lsp.handlers[inlay_hint_method] ~= tsc.handlers[inlay_hint_method],
  "tsc inlay filtering should remain scoped to the TypeScript client"
)

local eslint = require("plugins.lsp.servers.eslint")
local oxlint = require("plugins.lsp.servers.oxlint")
local original_project_lsp_servers = vim.g.project_lsp_servers
vim.g.project_lsp_servers = {}
local eslint_root = vim.fn.tempname()
local eslint_source_dir = vim.fs.joinpath(eslint_root, "packages", "app", "src")
vim.fn.mkdir(eslint_source_dir, "p")
local expected_eslint_root = vim.uv.fs_realpath(eslint_root) or vim.fs.normalize(eslint_root)
local eslint_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(eslint_buf, vim.fs.joinpath(eslint_source_dir, "app.ts"))

for _, config_name in ipairs({ "eslint.config.ts", "eslint.config.mts", "eslint.config.cts", ".eslintrc.cjs" }) do
  local config_path = vim.fs.joinpath(eslint_root, config_name)
  vim.fn.writefile({ "// test config" }, config_path)
  local detected_root
  eslint.root_dir(eslint_buf, function(root) detected_root = root end)
  check(
    detected_root and vim.fs.normalize(detected_root) == vim.fs.normalize(expected_eslint_root),
    "ESLint should detect config " .. config_name
  )
  vim.fn.delete(config_path)
end

for _, config_name in ipairs({ ".oxlintrc.json", ".oxlintrc.jsonc", "oxlint.config.ts", "oxlint.config.mts" }) do
  local config_path = vim.fs.joinpath(eslint_root, config_name)
  vim.fn.writefile({ "{}" }, config_path)
  local detected_root
  oxlint.root_dir(eslint_buf, function(root) detected_root = root end)
  check(
    detected_root and vim.fs.normalize(detected_root) == vim.fs.normalize(expected_eslint_root),
    "Oxlint should detect config " .. config_name
  )
  vim.fn.delete(config_path)
end

vim.fn.writefile({ "{}" }, vim.fs.joinpath(eslint_root, ".oxlintrc.json"))
local oxlint_root
eslint.root_dir(eslint_buf, function(root) oxlint_root = root end)
check(oxlint_root == nil, "Oxlint configuration alone should not start the ESLint server")
vim.fn.delete(eslint_root, "rf")
vim.api.nvim_buf_delete(eslint_buf, { force = true })
vim.g.project_lsp_servers = original_project_lsp_servers

local diff_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(diff_buf, "diffview:///project/revision/src/app.tsx")
check(vim.bo[diff_buf].buftype == "", "Diffview regression fixture must look like a writable index buffer")
for _, server in ipairs(languages.lsp_servers) do
  local root_called = false
  vim.lsp.config[server].root_dir(diff_buf, function() root_called = true end)
  check(not root_called, "LSP root guard must ignore Diffview buffers: " .. server)
end
vim.api.nvim_buf_delete(diff_buf, { force = true })

local real_buf = vim.api.nvim_create_buf(false, false)
local real_file = vim.fn.getcwd() .. "/init.lua"
vim.api.nvim_buf_set_name(real_buf, real_file)
local delegated_buf
local delegated_root
require("plugins.lsp.root").guard({
  root_dir = function(bufnr, on_dir)
    delegated_buf = bufnr
    on_dir("/project")
  end,
})(real_buf, function(root) delegated_root = root end)
check(delegated_buf == real_buf, "LSP root guard should delegate real files to the server resolver")
check(delegated_root == "/project", "LSP root guard should preserve the resolved root for real files")
vim.b[real_buf].workspace_security_quarantined = true
delegated_buf = nil
delegated_root = nil
require("plugins.lsp.root").guard({
  root_dir = function(bufnr, on_dir)
    delegated_buf = bufnr
    on_dir("/unsafe")
  end,
})(real_buf, function(root) delegated_root = root end)
check(delegated_buf == nil and delegated_root == nil, "LSP root guard must reject quarantined buffers")
vim.api.nvim_buf_delete(real_buf, { force = true })

local mason_map = require("mason-lspconfig.mappings").get_mason_map()
for _, server in ipairs(languages.mason_servers) do
  check(mason_map.lspconfig_to_package[server] ~= nil, "Mason server must use an lspconfig name: " .. server)
end

local completion = require("plugins.lsp.completion")
local blink_config = require("blink.cmp.config")
check(
  type(blink_config.keymap["<C-@>"]) == "table"
    and blink_config.keymap["<C-@>"][1] == "show"
    and type(blink_config.keymap["<C-space>"]) == "table"
    and blink_config.keymap["<C-space>"][1] == "show"
    and type(blink_config.keymap["<C-Space>"]) == "table"
    and blink_config.keymap["<C-Space>"][1] == "show",
  "Blink should support all terminal encodings of Ctrl-Space (<C-@>, <C-space>, <C-Space>)"
)
local ghost_text_enabled = blink_config.completion.ghost_text.enabled
if type(ghost_text_enabled) == "function" then ghost_text_enabled = ghost_text_enabled() end
check(ghost_text_enabled == true, "Blink should show the best completion as inline ghost text")
check(
  blink_config.completion.ghost_text.show_with_menu == false,
  "Inline ghost text should stay hidden while the full completion menu is open"
)
check(
  blink_config.sources.providers.sql_columns.async == true,
  "SQL column metadata should not block keyword and buffer completions"
)
check(
  blink_config.sources.providers.sql_tables.async == true,
  "SQL table metadata should not block keyword and buffer completions"
)
check(blink_config.signature.enabled == true, "Blink should show LSP signature help while entering function arguments")
check(
  blink_config.signature.trigger.enabled == true and blink_config.signature.trigger.show_on_trigger_character == true,
  "Blink signature help should open automatically after LSP trigger characters such as ("
)
check(
  blink_config.signature.window.show_documentation == false,
  "Blink signature help should stay compact; full documentation remains available through LSP hover"
)

local draw_cols = type(blink_config.completion.menu.draw.columns) == "function"
    and blink_config.completion.menu.draw.columns()
  or blink_config.completion.menu.draw.columns
check(
  type(draw_cols) == "table" and type(draw_cols[1]) == "table" and vim.tbl_contains(draw_cols[1], "label_description"),
  "Blink completion menu should include inline label_description in the label column"
)

local label_desc_comp = blink_config.completion.menu.draw.components.label_description
check(label_desc_comp ~= nil, "Blink completion menu should define a custom label_description component")
check(label_desc_comp.width.max == 30, "label_description should cap width at 30")
check(label_desc_comp.ellipsis == true, "label_description should enable ellipsis")
check(
  label_desc_comp.highlight == "BlinkCmpLabelDescription",
  "label_description should use BlinkCmpLabelDescription highlight"
)

local cwd = vim.fn.getcwd()
local path_test_file = vim.fs.joinpath(cwd, "lua", "core", "test.lua")
local path_desc = label_desc_comp.text({
  source_id = "path",
  item = { data = { full_path = path_test_file } },
})
check(
  path_desc == "lua/core/",
  "path source should format label_description relative to cwd: got " .. tostring(path_desc)
)

local lsp_desc = label_desc_comp.text({
  source_id = "lsp",
  label_description = "./components/Button",
})
check(lsp_desc == "./components/Button", "LSP source should preserve label_description: got " .. tostring(lsp_desc))

local empty_desc = label_desc_comp.text({
  source_id = "buffer",
})
check(empty_desc == "", "source without path or label_description should produce empty string")
local lua_completion_buf = vim.api.nvim_create_buf(false, true)
vim.bo[lua_completion_buf].filetype = "lua"
vim.api.nvim_set_current_buf(lua_completion_buf)
check(not blink_config.completion.menu.auto_show({ bufnr = lua_completion_buf }, {
  { source_id = "lsp", client_name = "lua_ls" },
}), "completion should remain manual unless triggered")
local sql_completion_buf = vim.api.nvim_create_buf(false, true)
vim.bo[sql_completion_buf].filetype = "sql"
check(not blink_config.completion.menu.auto_show({ bufnr = sql_completion_buf }, {
  { source_id = "sql_tables" },
}), "SQL completion should remain manual even when its metadata is prefetched")
vim.api.nvim_buf_delete(lua_completion_buf, { force = true })
vim.api.nvim_buf_delete(sql_completion_buf, { force = true })

local tabs = require("core.workspace_tabs")
local completion_root = tabs.root()
local completion_current = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(completion_current, vim.fs.joinpath(completion_root, ".completion-current.lua"))
vim.b[completion_current].workspace_security_root = completion_root
vim.bo[completion_current].filetype = "lua"
vim.api.nvim_set_current_buf(completion_current)

local same_workspace = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(same_workspace, vim.fs.joinpath(completion_root, ".completion-peer.lua"))
vim.b[same_workspace].workspace_security_root = completion_root
vim.bo[same_workspace].filetype = "lua"

local other_filetype = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(other_filetype, vim.fs.joinpath(completion_root, ".completion-peer.md"))
vim.b[other_filetype].workspace_security_root = completion_root
vim.bo[other_filetype].filetype = "markdown"

local other_workspace = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(other_workspace, vim.fs.joinpath(vim.fn.tempname(), "outside.lua"))
vim.b[other_workspace].workspace_security_root = vim.fn.tempname()
vim.bo[other_workspace].filetype = "lua"

local diffview_buffer = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(diffview_buffer, "diffview:///project/revision/source.lua")
vim.b[diffview_buffer].workspace_security_root = completion_root
vim.bo[diffview_buffer].filetype = "lua"

local git_artifact = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(git_artifact, vim.fs.joinpath(completion_root, ".completion-git-artifact.lua"))
vim.b[git_artifact].workspace_security_root = completion_root
vim.b[git_artifact].workspace_security_git_editor_artifact = true
vim.bo[git_artifact].filetype = "lua"

local completion_bufnrs = completion.buffer_completion_bufnrs()
check(vim.tbl_contains(completion_bufnrs, completion_current), "buffer completion should include the current file")
check(vim.tbl_contains(completion_bufnrs, same_workspace), "buffer completion should include same-workspace peers")
check(not vim.tbl_contains(completion_bufnrs, other_filetype), "buffer completion should reject other filetypes")
check(not vim.tbl_contains(completion_bufnrs, other_workspace), "buffer completion should reject other workspaces")
check(not vim.tbl_contains(completion_bufnrs, diffview_buffer), "buffer completion should reject Diffview buffers")
check(not vim.tbl_contains(completion_bufnrs, git_artifact), "buffer completion should reject Git editor artifacts")

for _, bufnr in ipairs({
  completion_current,
  same_workspace,
  other_filetype,
  other_workspace,
  diffview_buffer,
  git_artifact,
}) do
  vim.api.nvim_buf_delete(bufnr, { force = true })
end
local function sql_buffer(line)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].filetype = "sql"
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { line })
  vim.api.nvim_win_set_cursor(0, { 1, #line })
  return bufnr
end

local select_buf = sql_buffer("SELECT foo")
local select_tick = vim.b[select_buf].changedtick
check(completion.get_sql_context_cached() == "column", "SELECT context should prioritize columns")

local from_buf = sql_buffer("FROM users")
check(vim.b[from_buf].changedtick == select_tick, "SQL cache regression fixture requires matching changedtick values")
check(
  completion.get_sql_context_cached() == "table",
  "SQL context cache leaked across buffers with matching cursor and changedtick"
)
check(
  completion.detect_sql_context(from_buf, 1, #"users.", "users.") == "column",
  "qualified SQL identifier should prioritize columns"
)

vim.api.nvim_buf_delete(select_buf, { force = true })
vim.api.nvim_buf_delete(from_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("LSP characterization failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("LSP characterization passed: %d assertions"):format(assertions))
