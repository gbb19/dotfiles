local hover_mod = require("plugins.hurl.hover")
local schema_mod = require("plugins.hurl.graphql.schema")
local env_mod = require("plugins.hurl.environment")
local core_hover = require("core.hover")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then
    failures[#failures + 1] = message
  end
end

-- =========================================================================
-- 1. Symbol Extraction Tests
-- =========================================================================
local sym1 = hover_mod.get_symbol_at_cursor("GET {{base_url}}/users", 8)
check(sym1 ~= nil and sym1.kind == "hurl_var" and sym1.name == "base_url", "Cursor inside {{base_url}} should extract base_url")

local sym1_open = hover_mod.get_symbol_at_cursor("GET {{base_url}}/users", 4)
check(sym1_open ~= nil and sym1_open.kind == "hurl_var" and sym1_open.name == "base_url", "Cursor on opening {{ should extract base_url")

local sym1_close = hover_mod.get_symbol_at_cursor("GET {{base_url}}/users", 15)
check(sym1_close ~= nil and sym1_close.kind == "hurl_var" and sym1_close.name == "base_url", "Cursor on closing }} should extract base_url")

local sym_sec = hover_mod.get_symbol_at_cursor("[Asserts]", 3)
check(sym_sec ~= nil and sym_sec.kind == "hurl_section" and sym_sec.name == "[Asserts]", "Cursor on [Asserts] should extract section")

local sym_var = hover_mod.get_symbol_at_cursor("mutation DoPost($input: CreatePostInput!)", 17)
check(sym_var ~= nil and sym_var.kind == "gql_var" and sym_var.name == "input", "Cursor on $input should extract gql_var")

local sym_str = hover_mod.get_symbol_at_cursor('  "title": "Post Title"', 4)
check(sym_str ~= nil and sym_str.kind == "string" and sym_str.name == "title", 'Cursor on "title" should extract string')

local sym_word = hover_mod.get_symbol_at_cursor("  jsonpath \"$.id\" == 200", 4)
check(sym_word ~= nil and sym_word.kind == "word" and sym_word.name == "jsonpath", "Cursor on jsonpath should extract word")

local sym_method = hover_mod.get_symbol_at_cursor("POST https://api.com/v1", 1)
check(sym_method ~= nil and sym_method.kind == "word" and sym_method.name == "POST", "Cursor on POST should extract word")

-- =========================================================================
-- 2. Hurl Variable Resolution Tests (Environment Chain + Captures)
-- =========================================================================
local test_dir = "/tmp/test_hurl_hover_" .. os.time()
vim.fn.mkdir(test_dir, "p")
vim.fn.writefile({ "API_HOST=http://base.example.com", "PORT=8080" }, test_dir .. "/.env")
vim.fn.writefile({ "API_HOST=http://dev.example.com", "SECRET_KEY=dev_secret" }, test_dir .. "/.env.dev")

local test_hurl_file = test_dir .. "/test.hurl"
vim.fn.writefile({
  "POST {{API_HOST}}/api/login",
  "[Options]",
  "variable: local_timeout=5000",
  "HTTP 200",
  "[Captures]",
  "auth_token: jsonpath \"$.token\"",
  "",
  "GET {{API_HOST}}/api/profile",
  "Authorization: Bearer {{auth_token}}",
  "HTTP 200",
}, test_hurl_file)

local var_buf = vim.fn.bufadd(test_hurl_file)
vim.fn.bufload(var_buf)
env_mod.set(var_buf, "dev")

-- Test 2a: Variable with inheritance (.env -> .env.dev)
local var_doc = hover_mod.resolve_hurl_variable(var_buf, "API_HOST")
local var_text = table.concat(var_doc, "\n")
check(var_text:find("{{API_HOST}}") ~= nil, "Variable doc should contain {{API_HOST}} header")
check(var_text:find("http://dev.example.com") ~= nil, "Variable doc should have active value http://dev.example.com")
check(var_text:find("Inheritance") ~= nil, "Variable doc should display inheritance chain")
check(var_text:find("overridden") ~= nil, "Variable doc should mark base .env as overridden")
check(var_text:find("active") ~= nil, "Variable doc should mark .env.dev as active")

-- Test 2b: Captured variable
local cap_doc = hover_mod.resolve_hurl_variable(var_buf, "auth_token")
local cap_text = table.concat(cap_doc, "\n")
check(cap_text:find("{{auth_token}}") ~= nil, "Captured doc should contain {{auth_token}}")
check(cap_text:find("%[Captures%]") ~= nil, "Captured doc should note [Captures] Variable")
check(cap_text:find('jsonpath "%$.token"') ~= nil, "Captured doc should display jsonpath query")
check(cap_text:find("line 6") ~= nil, "Captured doc should specify line 6")

-- Test 2c: Option variable
local opt_doc = hover_mod.resolve_hurl_variable(var_buf, "local_timeout")
local opt_text = table.concat(opt_doc, "\n")
check(opt_text:find("5000") ~= nil, "Option doc should show value 5000")

-- Test 2d: Undefined variable
local undef_doc = hover_mod.resolve_hurl_variable(var_buf, "NON_EXISTENT")
local undef_text = table.concat(undef_doc, "\n")
check(undef_text:find("not defined") ~= nil, "Undefined variable doc should note it is not defined")

-- Test 2e: Secret variable with # @secret annotation
vim.fn.writefile({
  "API_HOST=http://base.example.com",
  "# @secret",
  "SECRET_TOKEN=super_secret_value",
}, test_dir .. "/.env")

local sec_doc = hover_mod.resolve_hurl_variable(var_buf, "SECRET_TOKEN")
local sec_text = table.concat(sec_doc, "\n")
check(sec_text:find("%[SECRET%]") ~= nil, "Secret doc should contain [SECRET] badge")
check(sec_text:find("••••••••") ~= nil, "Secret doc should mask value with bullets")
check(sec_text:find("super_secret_value") == nil, "Secret doc should NOT leak raw secret value")

-- =========================================================================
-- 3. GraphQL Hover Documentation Tests
-- =========================================================================
local test_schema_json = [[
{
  "data": {
    "__schema": {
      "queryType": { "name": "Query" },
      "mutationType": { "name": "Mutation" },
      "types": [
        {
          "kind": "OBJECT",
          "name": "Query",
          "fields": [
            {
              "name": "post",
              "description": "Fetch a post by ID",
              "args": [
                { "name": "id", "description": "Post ID", "type": { "kind": "NON_NULL", "ofType": { "kind": "SCALAR", "name": "ID" } } }
              ],
              "type": { "kind": "OBJECT", "name": "Post" }
            }
          ]
        },
        {
          "kind": "OBJECT",
          "name": "Mutation",
          "fields": [
            {
              "name": "createPost",
              "description": "Create a new post",
              "args": [
                { "name": "input", "description": "Post payload", "type": { "kind": "NON_NULL", "ofType": { "kind": "INPUT_OBJECT", "name": "CreatePostInput" } } }
              ],
              "type": { "kind": "OBJECT", "name": "Post" }
            }
          ]
        },
        {
          "kind": "OBJECT",
          "name": "Post",
          "description": "A blog post entity",
          "fields": [
            { "name": "id", "description": "Unique post identifier", "type": { "kind": "NON_NULL", "ofType": { "kind": "SCALAR", "name": "ID" } } },
            { "name": "title", "description": "Post title", "type": { "kind": "NON_NULL", "ofType": { "kind": "SCALAR", "name": "String" } } },
            { "name": "body", "description": "Post content", "type": { "kind": "SCALAR", "name": "String" } }
          ]
        },
        {
          "kind": "INPUT_OBJECT",
          "name": "CreatePostInput",
          "description": "Input for creating a post",
          "inputFields": [
            { "name": "title", "description": "Title of the post", "type": { "kind": "NON_NULL", "ofType": { "kind": "SCALAR", "name": "String" } } },
            { "name": "body", "description": "Body of the post", "type": { "kind": "SCALAR", "name": "String" } }
          ]
        }
      ]
    }
  }
}
]]

local schema = schema_mod.parse(test_schema_json)
check(schema ~= nil, "GraphQL schema should be parsed successfully")

local gql_block_lines = {
  "mutation DoCreatePost($input: CreatePostInput!) {",
  "  createPost(input: $input) {",
  "    id",
  "    title",
  "    body",
  "  }",
  "}",
  "",
  "variables {",
  "  \"input\": {",
  "    \"title\": \"Hello World\",",
  "    \"body\": \"Post body\"",
  "  }",
  "}",
}

-- Test 3a: GraphQL keyword hover (mutation)
local kw_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 1, 2, { kind = "word", name = "mutation" })
check(kw_doc ~= nil and table.concat(kw_doc, "\n"):find("GraphQL operation that modifies") ~= nil, "Keyword 'mutation' should return documentation")

-- Test 3b: Operation variable hover ($input)
local var_op_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 1, 24, { kind = "gql_var", name = "input" })
check(var_op_doc ~= nil, "Operation variable $input hover should return doc")
local var_op_text = table.concat(var_op_doc, "\n")
check(var_op_text:find("$input: CreatePostInput!", 1, true) ~= nil, "Doc should have $input: CreatePostInput!")
check(var_op_text:find("Input Object", 1, true) ~= nil, "Doc should detail CreatePostInput as Input Object")
check(var_op_text:find("title", 1, true) ~= nil, "Doc should list CreatePostInput input field 'title'")

-- Test 3c: Mutation field hover (createPost)
local mut_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 2, 5, { kind = "word", name = "createPost" })
check(mut_doc ~= nil, "Mutation createPost hover should return doc")
local mut_text = table.concat(mut_doc, "\n")
check(mut_text:find("mutation createPost") ~= nil, "createPost doc should have signature")
check(mut_text:find("Create a new post") ~= nil, "createPost doc should have description")
check(mut_text:find("Return Type") ~= nil, "createPost doc should have return type Post")

-- Test 3d: Object field hover (Post.title)
local field_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 4, 6, { kind = "word", name = "title" })
check(field_doc ~= nil, "Field Post.title hover should return doc")
local field_text = table.concat(field_doc, "\n")
check(field_text:find("Post.title: String!") ~= nil, "Post.title doc should show Post.title: String!")
check(field_text:find("Post title") ~= nil, "Post.title doc should have description")

-- Test 3e: Variable root key hover ("input" in variables block)
local var_key_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 10, 4, { kind = "string", name = "input" })
check(var_key_doc ~= nil, 'Variables block "input" key hover should return doc')
check(table.concat(var_key_doc, "\n"):find("$input: CreatePostInput!", 1, true) ~= nil, '"input" key doc should resolve to $input operation variable')

-- Test 3f: Variable input field hover ("title" in variables block)
local var_field_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 11, 6, { kind = "string", name = "title" })
check(var_field_doc ~= nil, 'Variables block "title" field hover should return doc')
local var_field_text = table.concat(var_field_doc, "\n")
check(var_field_text:find("CreatePostInput.title: String!") ~= nil, '"title" field doc should resolve to CreatePostInput.title: String!')

-- Test 3g: Named type hover (CreatePostInput)
local type_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 1, 35, { kind = "word", name = "CreatePostInput" })
check(type_doc ~= nil, "CreatePostInput type hover should return doc")
check(table.concat(type_doc, "\n"):find("Input Object") ~= nil, "CreatePostInput type doc should show Input Object")

-- Test 3h: Query operation hover (post)
local query_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 1, 0, { kind = "word", name = "post" })
check(query_doc ~= nil, "Query post hover should return doc")
check(table.concat(query_doc, "\n"):find("query post") ~= nil, "Query post doc should show query post signature")

-- Test 3i: Value position hover in variables block (e.g. on string value "Hello World")
local var_val_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 11, 16, { kind = "string", name = "Hello World" })
check(var_val_doc ~= nil, 'Variables block value hover should return doc')
local var_val_text = table.concat(var_val_doc, "\n")
check(var_val_text:find("CreatePostInput.title: String!") ~= nil, 'Value position doc should resolve to enclosing field CreatePostInput.title')

-- Test 3j: variables keyword hover
local var_kw_doc = hover_mod.resolve_graphql_hover(var_buf, nil, gql_block_lines, 9, 2, { kind = "word", name = "variables" })
check(var_kw_doc ~= nil, 'Keyword "variables" hover should return doc')
local var_kw_text = table.concat(var_kw_doc, "\n")
check(var_kw_text:find("Hurl native variables block") ~= nil, '"variables" keyword should document Hurl native variables block')

-- Test 3k: vim.NIL userdata descriptions should not cause concatenation error
local schema_with_userdata = {
  types = {
    CreatePostInput = {
      name = "CreatePostInput",
      kind = "INPUT_OBJECT",
      description = vim.NIL,
      inputFields = {
        { name = "title", description = vim.NIL, type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "String" } } },
        { name = "body", description = vim.NIL, type = { kind = "SCALAR", name = "String" } },
      },
    },
  },
}
local nil_desc_doc = hover_mod.resolve_graphql_hover(var_buf, schema_with_userdata, gql_block_lines, 11, 6, { kind = "string", name = "title" })
check(nil_desc_doc ~= nil, "resolve_graphql_hover should handle vim.NIL descriptions safely")
check(table.concat(nil_desc_doc, "\n"):find("CreatePostInput.title: String!") ~= nil, "Doc should still render type without description")

-- Test 3l: Operation name hover (DoCreatePost)
local op_name_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 1, 12, { kind = "word", name = "DoCreatePost" })
check(op_name_doc ~= nil, "Operation name DoCreatePost hover should return doc")
local op_name_text = table.concat(op_name_doc, "\n")
check(op_name_text:find("mutation DoCreatePost") ~= nil, "Op doc should have signature mutation DoCreatePost")
check(op_name_text:find("$input", 1, true) ~= nil and op_name_text:find("CreatePostInput!", 1, true) ~= nil, "Op doc should list declared variable $input")

-- Test 3m: Argument hover on mutation field (input)
local arg_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 2, 14, { kind = "word", name = "input" })
check(arg_doc ~= nil, "Argument 'input' hover should return doc")
local arg_text = table.concat(arg_doc, "\n")
check(arg_text:find("Argument.*on.*createPost") ~= nil, "Arg doc should specify Argument on createPost")
check(arg_text:find("CreatePostInput!", 1, true) ~= nil, "Arg doc should show type CreatePostInput!")

-- Test 3n: Mutation return type fields summary
local fresh_mut_doc = hover_mod.resolve_graphql_hover(var_buf, schema, gql_block_lines, 2, 5, { kind = "word", name = "createPost" })
local fresh_mut_text = table.concat(fresh_mut_doc, "\n")
check(fresh_mut_text:find("Return Type Fields") ~= nil, "Mutation doc should include Return Type Fields section")
check(fresh_mut_text:find("title") ~= nil, "Mutation doc should list Post return field title")




-- =========================================================================
-- 4. Hurl Native Documentation Tests (Sections, Predicates, Methods)
-- =========================================================================
local sec_doc = hover_mod.resolve_hurl_doc({ kind = "hurl_section", name = "[Asserts]" })
check(sec_doc ~= nil and table.concat(sec_doc, "\n"):find("Specifies assertions") ~= nil, "[Asserts] should return documentation")

local cap_sec_doc = hover_mod.resolve_hurl_doc({ kind = "hurl_section", name = "[Captures]" })
check(cap_sec_doc ~= nil and table.concat(cap_sec_doc, "\n"):find("Extracts values") ~= nil, "[Captures] should return documentation")

local opt_sec_doc = hover_mod.resolve_hurl_doc({ kind = "hurl_section", name = "[Options]" })
check(opt_sec_doc ~= nil and table.concat(opt_sec_doc, "\n"):find("Configures execution options") ~= nil, "[Options] should return documentation")

local jp_doc = hover_mod.resolve_hurl_doc({ kind = "word", name = "jsonpath" })
check(jp_doc ~= nil and table.concat(jp_doc, "\n"):find("JSONPath expressions") ~= nil, "jsonpath should return documentation")

local stat_doc = hover_mod.resolve_hurl_doc({ kind = "word", name = "status" })
check(stat_doc ~= nil and table.concat(stat_doc, "\n"):find("HTTP response status code") ~= nil, "status should return documentation")

local dur_doc = hover_mod.resolve_hurl_doc({ kind = "word", name = "duration" })
check(dur_doc ~= nil and table.concat(dur_doc, "\n"):find("total response time") ~= nil, "duration should return documentation")

local method_doc = hover_mod.resolve_hurl_doc({ kind = "word", name = "POST" })
check(method_doc ~= nil and table.concat(method_doc, "\n"):find("Submits an entity") ~= nil, "POST method should return documentation")

-- =========================================================================
-- 5. Interactive Floating Window Lifecycle (Double K Focus & q Close)
-- =========================================================================
local interactive_buf = vim.api.nvim_create_buf(false, true)
vim.bo[interactive_buf].filetype = "hurl"
vim.api.nvim_buf_set_lines(interactive_buf, 0, -1, false, {
  "GET {{API_HOST}}/test",
  "HTTP 200",
  "[Asserts]",
  "status == 200",
})
vim.api.nvim_set_current_buf(interactive_buf)
local orig_win = vim.api.nvim_get_current_win()

-- Cursor on [Asserts] (line 3, col 2)
vim.api.nvim_win_set_cursor(orig_win, { 3, 2 })

-- First K call: opens floating window
local f_buf1, f_win1 = hover_mod.show_hover(interactive_buf, orig_win)
check(f_win1 ~= nil and vim.api.nvim_win_is_valid(f_win1), "First K should open a valid floating preview window")
check(vim.api.nvim_get_current_win() == orig_win, "First K should keep focus on source window")

local f_cfg = vim.api.nvim_win_get_config(f_win1)
check(f_cfg.border ~= nil and #f_cfg.border == 8, "Hover window must have an 8-segment border")
check(f_cfg.border[1] == "╭", "Hover window must have rounded border with ╭ corner")
check(f_cfg.title ~= nil and #f_cfg.title > 0, "Hover window should have a contextual title")

-- Second K call: should focus into the floating window
local f_buf2, f_win2 = hover_mod.show_hover(interactive_buf, orig_win)
check(f_win2 == f_win1, "Second K should target the existing floating window")
check(vim.api.nvim_get_current_win() == f_win1, "Second K should jump and focus into the floating window")

-- Inside float window: close via core_hover.close
core_hover.close(f_win1)
check(not vim.api.nvim_win_is_valid(f_win1), "Window should be closed after core_hover.close")
check(vim.api.nvim_get_current_win() == orig_win, "Focus should be restored to original source window")

-- Cleanup
pcall(vim.api.nvim_buf_delete, interactive_buf, { force = true })
pcall(vim.api.nvim_buf_delete, var_buf, { force = true })
vim.fn.delete(test_dir, "rf")

if #failures > 0 then
  error(("Hurl hover test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl hover test passed: %d assertions"):format(assertions))
