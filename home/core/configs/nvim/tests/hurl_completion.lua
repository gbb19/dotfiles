local env_mod = require("plugins.hurl.environment")
local HurlVarSource = require("plugins.hurl.completion")
local lsp_comp = require("plugins.lsp.completion")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

-- =========================================================================
-- 1. Setup Environment and Buffer
-- =========================================================================
local temp_dir = vim.fn.tempname()
vim.fn.mkdir(temp_dir, "p")
vim.fn.mkdir(vim.fs.joinpath(temp_dir, ".git"), "p")

local env_base = vim.fs.joinpath(temp_dir, ".env")
local env_dev = vim.fs.joinpath(temp_dir, ".env.dev")
vim.fn.writefile({ "BASE_URL=http://localhost:3000", "TIMEOUT=5000" }, env_base)
vim.fn.writefile({
  "BASE_URL=http://dev.example.com",
  "# @secret",
  "API_KEY=dev_secret_123",
  "INLINE_SECRET=inline_val_456 # @secret",
  "# [secrets:begin]",
  "BLOCK_SECRET=block_val_789",
  "# [secrets:end]",
}, env_dev)

local hurl_content = {
  "# Request 1: Login",
  "POST {{BASE_URL}}/auth/login",
  "[Options]",
  "variable: retries=3",
  "HTTP 200",
  "[Captures]",
  "# @secret",
  'session_token: jsonpath "$.token"',
  'user_id: jsonpath "$.user.id"',
  "",
  "# Request 2: Profile",
  "GET {{BASE_URL}}/users/{{user_id}}",
  "Authorization: Bearer {{session_token}}",
}

local hurl_file = vim.fs.joinpath(temp_dir, "api.hurl")
vim.fn.writefile(hurl_content, hurl_file)

local test_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(test_buf, hurl_file)
vim.api.nvim_buf_set_lines(test_buf, 0, -1, false, hurl_content)
vim.bo[test_buf].filetype = "hurl"

env_mod.set(test_buf, "dev")

-- =========================================================================
-- 2. Test M.get_all_variables and Secret Pragma Annotations
-- =========================================================================
local all_vars = env_mod.get_all_variables(test_buf)

check(all_vars["BASE_URL"] ~= nil, "BASE_URL should be defined")
check(all_vars["BASE_URL"].value == "http://dev.example.com", "BASE_URL should take dev override")
check(all_vars["BASE_URL"].is_secret == false, "BASE_URL should NOT be marked as secret")
check(all_vars["TIMEOUT"] ~= nil and all_vars["TIMEOUT"].value == "5000", "TIMEOUT should inherit from base .env")

-- Pragma # @secret tests
check(all_vars["API_KEY"] ~= nil and all_vars["API_KEY"].value == "dev_secret_123", "API_KEY should come from .env.dev")
check(all_vars["API_KEY"].is_secret == true, "API_KEY should be marked as secret via line # @secret")

-- Inline # @secret tests
check(all_vars["INLINE_SECRET"] ~= nil and all_vars["INLINE_SECRET"].value == "inline_val_456", "INLINE_SECRET value should be clean")
check(all_vars["INLINE_SECRET"].is_secret == true, "INLINE_SECRET should be marked as secret via inline # @secret")

-- Block # [secrets:begin] tests
check(all_vars["BLOCK_SECRET"] ~= nil and all_vars["BLOCK_SECRET"].value == "block_val_789", "BLOCK_SECRET value should be captured")
check(all_vars["BLOCK_SECRET"].is_secret == true, "BLOCK_SECRET should be marked as secret via [secrets:begin]")

-- Options & Captures secret tests
check(all_vars["retries"] ~= nil and all_vars["retries"].value == "3", "retries should be captured from [Options]")
check(all_vars["session_token"] ~= nil, "session_token should be captured from [Captures]")
check(all_vars["session_token"].is_secret == true, "session_token should be marked as secret via # @secret in [Captures]")
check(all_vars["user_id"] ~= nil and all_vars["user_id"].is_secret == false, "user_id should NOT be marked as secret")

-- Test max_line scoping for captures/options
local scoped_vars = env_mod.get_all_variables(test_buf, 4)
check(scoped_vars["retries"] ~= nil, "retries on L4 should be included when max_line is 4")
check(scoped_vars["session_token"] == nil, "session_token on L8 should NOT be included when max_line is 4")

-- =========================================================================
-- 3. Test HurlVarSource Completion Source & Secret Masking
-- =========================================================================
local source = HurlVarSource.new()
local triggers = source:get_trigger_characters()
check(#triggers == 1 and triggers[1] == "{", "Trigger character should be '{'")

-- Test 3.1: Non-matching context (no {{ prefix)
local response_none = nil
source:get_completions({
  bufnr = test_buf,
  line = "GET https://example.com/api",
  cursor = { 1, 20 },
}, function(res) response_none = res end)

check(response_none ~= nil and #response_none.items == 0, "No completions should be returned outside {{")

-- Test 3.2: Typing {{ with masked secrets
local response_open = nil
source:get_completions({
  bufnr = test_buf,
  line = "Authorization: Bearer {{",
  cursor = { 13, 24 },
}, function(res) response_open = res end)

check(response_open ~= nil and #response_open.items > 0, "Completions should be returned when typing {{")

local has_token = false
for _, item in ipairs(response_open.items) do
  if item.label == "session_token" then
    has_token = true
    check(item.kind == vim.lsp.protocol.CompletionItemKind.Variable, "Kind should be Variable")
    check(item.insertText == "session_token}}", "insertText should append }} when at line end")
    check(item.sortText:match("^0_"), "Captures should sort first (sortText starts with 0_)")
    check(item.detail:find("••••••••") ~= nil, "session_token detail should be masked: got " .. tostring(item.detail))
    check(item.detail:find("%[secret%]") ~= nil, "session_token detail should have [secret] tag")
    check(item.documentation:find("••••••••") ~= nil, "session_token doc should mask expression")
    check(item.documentation:find("%[SECRET%]") ~= nil, "session_token doc should have [SECRET] badge")
  elseif item.label == "API_KEY" then
    check(item.detail:find("••••••••") ~= nil, "API_KEY detail should be masked")
    check(item.detail:find("dev_secret_123") == nil, "API_KEY detail should NOT contain plain secret")
    check(item.documentation:find("••••••••") ~= nil, "API_KEY doc should be masked")
  elseif item.label == "BASE_URL" then
    check(item.insertText == "BASE_URL}}", "insertText for BASE_URL should append }}")
    check(item.detail:find("http://dev.example.com") ~= nil, "BASE_URL detail should be plain text")
  end
end
check(has_token, "session_token capture should be in completion list")

-- Test 3.3: Typing inside already-closed {{}} (suffix should be empty)
local response_closed = nil
source:get_completions({
  bufnr = test_buf,
  line = "GET {{user}}",
  cursor = { 12, 8 }, -- cursor right after 'user', before '}}'
}, function(res) response_closed = res end)

check(response_closed ~= nil and #response_closed.items > 0, "Completions should match inside {{}}")
for _, item in ipairs(response_closed.items) do
  if item.label == "user_id" then
    check(item.insertText == "user_id", "insertText should not append extra }} when already present: got " .. tostring(item.insertText))
  end
end

-- Test 3.4: Typing with single closing brace {{} (suffix should be single })
local response_single = nil
source:get_completions({
  bufnr = test_buf,
  line = "GET {{user}",
  cursor = { 12, 8 }, -- cursor right after 'user', before '}'
}, function(res) response_single = res end)

check(response_single ~= nil and #response_single.items > 0, "Completions should match with single }")
for _, item in ipairs(response_single.items) do
  if item.label == "user_id" then
    check(item.insertText == "user_id}", "insertText should append single } when only one } is present: got " .. tostring(item.insertText))
  end
end

-- Test 3.5: Toggle secrets unmasking and re-masking
env_mod.toggle_secrets()
check(env_mod.is_secret_masked() == false, "toggle_secrets should unmask secrets")

local response_unmasked = nil
source:get_completions({
  bufnr = test_buf,
  line = "GET {{API_",
  cursor = { 13, 8 },
}, function(res) response_unmasked = res end)

for _, item in ipairs(response_unmasked.items) do
  if item.label == "API_KEY" then
    check(item.detail:find("dev_secret_123") ~= nil, "unmasked detail should reveal secret value: got " .. tostring(item.detail))
    check(item.documentation:find("dev_secret_123") ~= nil, "unmasked doc should reveal secret value")
  end
end

env_mod.toggle_secrets()
check(env_mod.is_secret_masked() == true, "toggle_secrets should re-mask secrets")

-- =========================================================================
-- 4. Test Blink auto_show behavior
-- =========================================================================
local dummy_blink = { setup = function(cfg) blink_config = cfg end }
lsp_comp.setup(dummy_blink)

check(blink_config ~= nil, "blink.setup was called")
local auto_show_fn = blink_config.completion.menu.auto_show
check(type(auto_show_fn) == "function", "auto_show should be a function")

check(auto_show_fn({}, { { source_id = "hurl_variables" } }) == true, "auto_show should return true for hurl_variables")
check(auto_show_fn({}, { { source_id = "lsp" } }) == false, "auto_show should return false for lsp")
check(auto_show_fn({}, { { source_id = "sql_tables" } }) == false, "auto_show should return false for sql_tables")
check(auto_show_fn({}, {}) == false, "auto_show should return false for empty items")

-- =========================================================================
-- Cleanup
-- =========================================================================
pcall(vim.api.nvim_buf_delete, test_buf, { force = true })
pcall(vim.fn.delete, temp_dir, "rf")

if #failures > 0 then
  error(("Hurl completion test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl completion test passed: %d assertions"):format(assertions))
