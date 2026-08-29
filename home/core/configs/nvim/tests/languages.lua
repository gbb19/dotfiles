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
  "http",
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
for filetype, owner in pairs(languages.formatter_owners) do
  check(type(require("languages." .. owner)) == "table", "formatter owner should be a language module: " .. filetype)
end
for filetype in pairs(languages.formatters) do
  check(languages.formatter_owners[filetype] ~= nil, "formatter should have exactly one owner: " .. filetype)
end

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
  check_set(typescript.servers, { "vtsls", "eslint", "oxlint" }, "targeted TypeScript servers changed")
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
