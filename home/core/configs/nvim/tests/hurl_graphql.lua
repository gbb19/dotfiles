local schema_mod = require("plugins.hurl.graphql.schema")
local gql_mod = require("plugins.hurl.graphql")
local completion_mod = require("plugins.hurl.graphql.completion")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then
    failures[#failures + 1] = message
  end
end

-- Test 1: Type formatting and unwrapping
local sample_type_scalar = { kind = "SCALAR", name = "String" }
local sample_type_non_null = { kind = "NON_NULL", ofType = sample_type_scalar }
local sample_type_list = { kind = "LIST", ofType = sample_type_non_null }
local sample_type_non_null_list = { kind = "NON_NULL", ofType = sample_type_list }

check(schema_mod.format_type(sample_type_scalar) == "String", "format_type scalar should be String")
check(schema_mod.format_type(sample_type_non_null) == "String!", "format_type non-null should be String!")
check(schema_mod.format_type(sample_type_list) == "[String!]", "format_type list should be [String!]")
check(schema_mod.format_type(sample_type_non_null_list) == "[String!]!", "format_type non-null list should be [String!]!")
check(schema_mod.unwrap_type_name(sample_type_non_null_list) == "String", "unwrap_type_name should resolve to String")

-- Test 2: Schema parsing from introspection JSON
local mock_introspection = {
  data = {
    __schema = {
      queryType = { name = "Query" },
      mutationType = { name = "Mutation" },
      types = {
        {
          name = "Query",
          kind = "OBJECT",
          fields = {
            {
              name = "characters",
              description = "Get list of characters",
              args = {
                {
                  name = "page",
                  type = { kind = "SCALAR", name = "Int" },
                  defaultValue = "1",
                },
                {
                  name = "name",
                  type = { kind = "SCALAR", name = "String" },
                },
              },
              type = {
                kind = "OBJECT",
                name = "Characters",
              },
            },
            {
              name = "character",
              description = "Get single character by ID",
              args = {
                {
                  name = "id",
                  type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "ID" } },
                },
              },
              type = {
                kind = "OBJECT",
                name = "Character",
              },
            },
          },
        },
        {
          name = "Mutation",
          kind = "OBJECT",
          fields = {
            {
              name = "updateCharacter",
              description = "Update character info",
              args = {
                {
                  name = "id",
                  type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "ID" } },
                },
                {
                  name = "input",
                  type = { kind = "NON_NULL", ofType = { kind = "INPUT_OBJECT", name = "UpdateCharacterInput" } },
                },
              },
              type = {
                kind = "OBJECT",
                name = "Character",
              },
            },
          },
        },
        {
          name = "UpdateCharacterInput",
          kind = "INPUT_OBJECT",
          inputFields = {
            { name = "name", type = { kind = "SCALAR", name = "String" } },
            { name = "status", type = { kind = "SCALAR", name = "String" } },
          },
        },
        {
          name = "Characters",
          kind = "OBJECT",
          fields = {
            {
              name = "info",
              type = { kind = "OBJECT", name = "Info" },
            },
            {
              name = "results",
              type = {
                kind = "LIST",
                ofType = { kind = "OBJECT", name = "Character" },
              },
            },
          },
        },
        {
          name = "Info",
          kind = "OBJECT",
          fields = {
            { name = "count", type = { kind = "SCALAR", name = "Int" } },
            { name = "pages", type = { kind = "SCALAR", name = "Int" } },
          },
        },
        {
          name = "Character",
          kind = "OBJECT",
          fields = {
            { name = "id", type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "ID" } } },
            { name = "name", type = { kind = "SCALAR", name = "String" } },
            { name = "status", type = { kind = "SCALAR", name = "String" } },
            { name = "species", type = { kind = "SCALAR", name = "String" } },
          },
        },
      },
    },
  },
}

local parsed = schema_mod.parse(mock_introspection)
check(parsed ~= nil, "schema_mod.parse should succeed")
check(#parsed.queries == 2, "should parse 2 queries")
check(#parsed.mutations == 1, "should parse 1 mutation")
check(parsed.types["Character"] ~= nil, "should index Character type")
check(parsed.types["Characters"] ~= nil, "should index Characters type")
check(parsed.types["Info"] ~= nil, "should index Info type")

local q_char = parsed.queries[1].name == "character" and parsed.queries[1] or parsed.queries[2]
check(q_char.name == "character", "query name should be character")
check(q_char.formatted_args == "(id: ID!)", "formatted_args should be (id: ID!)")
check(q_char.return_type == "Character", "return_type should be Character")

-- Test 3: Query template generation
local snippet = schema_mod.generate_snippet(q_char, parsed)
check(snippet:match("query GetCharacter"), "snippet should contain 'query GetCharacter'")
check(snippet:match('character%(id: "1"%)'), "snippet should include id parameter")
check(snippet:match("id"), "snippet should include field 'id'")
check(snippet:match("name"), "snippet should include field 'name'")

-- Test 4: AST Context Resolution and Scope Tracking
local text_info = [[
query GetCharacters {
  characters(page: 1) {
    info {
]]
local ctx_info = schema_mod.resolve_cursor_context(text_info, parsed)
check(ctx_info.context == "selection", "context inside info should be 'selection'")
check(ctx_info.type_name == "Info", "enclosing type inside info should be 'Info'")

local text_results = [[
query GetCharacters {
  characters(page: 1) {
    info { count }
    results {
]]
local ctx_results = schema_mod.resolve_cursor_context(text_results, parsed)
check(ctx_results.context == "selection", "context inside results should be 'selection'")
check(ctx_results.type_name == "Character", "enclosing type inside results should be 'Character'")

local text_args = [[
query GetCharacters {
  characters(
]]
local ctx_args = schema_mod.resolve_cursor_context(text_args, parsed)
check(ctx_args.context == "args", "context inside characters( should be 'args'")
check(ctx_args.field_name == "characters", "arg field should be 'characters'")
check(ctx_args.field_def ~= nil and #ctx_args.field_def.args == 2, "characters field should have 2 args")

-- Test 4b: Mutation Scope and Input Objects
local text_mutation_input = [[
mutation {
  updateCharacter(input: {
]]
local ctx_mut_inp = schema_mod.resolve_cursor_context(text_mutation_input, parsed)
check(ctx_mut_inp.context == "args", "context inside mutation input should be 'args'")
check(ctx_mut_inp.input_type_name == "UpdateCharacterInput", "input_type_name should be UpdateCharacterInput")

local text_mutation_return = [[
mutation {
  updateCharacter(id: "1", input: { name: "Rick" }) {
]]
local ctx_mut_ret = schema_mod.resolve_cursor_context(text_mutation_return, parsed)
check(ctx_mut_ret.context == "selection", "context inside mutation return should be 'selection'")
check(ctx_mut_ret.type_name == "Character", "return type should be Character")

local mut_snippet = schema_mod.generate_snippet(parsed.mutations[1], parsed)
check(mut_snippet:match("mutation DoUpdateCharacter"), "snippet should contain 'mutation DoUpdateCharacter'")
check(mut_snippet:match('input: { name: "test", status: "test" }'), "mutation snippet should populate input object fields")

-- Test 5: Endpoint detection (direct and via variable)
local test_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_lines(test_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "query {",
  "  characters {",
  "    info {",
  "      count",
  "    }",
  "    results {",
  "      name",
  "    }",
  "  }",
  "}",
  "```",
  "HTTP 200",
})

local detected_endpoint = gql_mod.get_endpoint(test_buf)
check(detected_endpoint == "https://rickandmortyapi.com/graphql", "get_endpoint should find GraphQL URL from buffer")

-- Test 6: Blink Completion Scoping
local provider = completion_mod.new()

-- 6a: Outside GraphQL fence -> should return 0 items
local outside_ctx = {
  bufnr = test_buf,
  cursor = { 1, 4 },
  line = "POST https://rickandmortyapi.com/graphql",
}
local outside_res = nil
provider:get_completions(outside_ctx, function(res)
  outside_res = res
end)
check(outside_res ~= nil and #outside_res.items == 0, "completions outside ```graphql must return empty list")

-- 6b: Inside GraphQL fence at root -> should return keywords like query/mutation
local root_ctx = {
  bufnr = test_buf,
  cursor = { 3, 0 },
  line = "",
}
local root_res = nil
provider:get_completions(root_ctx, function(res)
  root_res = res
end)
check(root_res ~= nil and #root_res.items > 0, "root completions inside ```graphql should return items")
local has_query_kw = false
for _, item in ipairs(root_res.items) do
  if item.label == "query" or item.label == "mutation" then
    has_query_kw = true
    break
  end
end
check(has_query_kw, "root completions should include GraphQL keywords like 'query' or 'mutation'")

-- 6c: Inside info { ... } -> MUST ONLY suggest Info fields (count, pages), NOT character!
local test_info_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_lines(test_info_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "query GetCharacters {",
  "  characters(page: 1) {",
  "    info {",
  "      ",
  "    }",
  "  }",
  "}",
  "```",
})
-- Pre-cache schema for this test buffer
vim.b[test_info_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
-- Warm up cache with parsed mock
local init_mod = require("plugins.hurl.graphql")
-- Inject mock schema into cache
local _, cached_table = debug.getupvalue(init_mod.download_schema, 1)
if cached_table then
  cached_table["https://rickandmortyapi.com/graphql"] = parsed
end

local info_ctx = {
  bufnr = test_info_buf,
  cursor = { 6, 6 },
  line = "      ",
}

-- Test resolve_cursor_context on info block text directly
local block_info_text = "query GetCharacters {\n  characters(page: 1) {\n    info {\n      "
local ctx_res_info = schema_mod.resolve_cursor_context(block_info_text, parsed)
check(ctx_res_info.context == "selection", "context must be selection")
check(ctx_res_info.type_name == "Info", "type_name must be Info")
local info_has_count = false
local info_has_pages = false
local info_has_character = false
for _, f in ipairs(ctx_res_info.type_def.fields) do
  if f.name == "count" then info_has_count = true end
  if f.name == "pages" then info_has_pages = true end
  if f.name == "character" or f.name == "characters" then info_has_character = true end
end
check(info_has_count and info_has_pages, "Info fields must include 'count' and 'pages'")
check(not info_has_character, "Info fields MUST NOT include 'character' or 'characters'!")

-- 6d: Inside results { ... } -> MUST ONLY suggest Character fields (id, name, status, species)
local block_results_text = "query GetCharacters {\n  characters(page: 1) {\n    info { count }\n    results {\n      "
local ctx_res_results = schema_mod.resolve_cursor_context(block_results_text, parsed)
check(ctx_res_results.context == "selection", "context must be selection")
check(ctx_res_results.type_name == "Character", "type_name must be Character")
local char_has_status = false
local char_has_species = false
local char_has_count = false
for _, f in ipairs(ctx_res_results.type_def.fields) do
  if f.name == "status" then char_has_status = true end
  if f.name == "species" then char_has_species = true end
  if f.name == "count" or f.name == "pages" then char_has_count = true end
end
check(char_has_status and char_has_species, "Character fields must include 'status' and 'species'")
check(not char_has_count, "Character fields MUST NOT include Info field 'count'!")

-- 6e: Inside characters( ... ) -> MUST ONLY suggest arguments of characters (page, name)
local block_args_text = "query GetCharacters {\n  characters(\n    "
local ctx_res_args = schema_mod.resolve_cursor_context(block_args_text, parsed)
check(ctx_res_args.context == "args", "context must be args")
check(ctx_res_args.field_name == "characters", "field_name must be characters")
check(ctx_res_args.field_def ~= nil, "field_def must be found for characters")
local args_has_page = false
local args_has_name = false
local args_has_id = false
for _, a in ipairs(ctx_res_args.field_def.args) do
  if a.name == "page" then args_has_page = true end
  if a.name == "name" then args_has_name = true end
  if a.name == "id" then args_has_id = true end
end
check(args_has_page and args_has_name, "arguments must include 'page' and 'name'")
check(not args_has_id, "arguments MUST NOT include 'id' (which belongs to character query)!")

-- 6f: Input Object Snippet Generation
local input_snip = schema_mod.generate_input_object_snippet("UpdateCharacterInput", parsed.types, true)
check(input_snip:match("name:"), "input snippet must contain name:")
check(input_snip:match("status:"), "input snippet must contain status:")

-- 6g: Value position detection inside input object
local text_value_pos = "mutation { updateCharacter(input: { name: "
local ctx_val_pos = schema_mod.resolve_cursor_context(text_value_pos, parsed)
check(ctx_val_pos.context == "args", "context must be args")
check(ctx_val_pos.is_value_pos == true, "is_value_pos must be true after colon")
check(ctx_val_pos.input_type_name == "UpdateCharacterInput", "input_type_name must be UpdateCharacterInput")
check(ctx_val_pos.input_field_name == "name", "input_field_name must be name")

-- 6h: Value completions for String field
local test_val_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_val_buf].filetype = "hurl"
vim.b[test_val_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
vim.api.nvim_buf_set_lines(test_val_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "mutation {",
  "  updateCharacter(input: { name: ",
  "```",
})
local val_res = nil
provider:get_completions({ bufnr = test_val_buf, cursor = { 4, 33 }, line = "  updateCharacter(input: { name: " }, function(res)
  val_res = res
end)
check(val_res ~= nil and #val_res.items > 0, "value completions should return items")
local has_empty_string = false
local has_sample_string = false
for _, it in ipairs(val_res.items) do
  if it.label == '""' then has_empty_string = true end
  if it.label == '"name"' then has_sample_string = true end
end
check(has_empty_string, "string value completion must offer empty string '\"\"'")
check(has_sample_string, "string value completion must offer sample string '\"name\"'")
pcall(vim.api.nvim_buf_delete, test_val_buf, { force = true })

-- 6i: Argument completion for input object provides { ... } template
local test_arg_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_arg_buf].filetype = "hurl"
vim.b[test_arg_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
vim.api.nvim_buf_set_lines(test_arg_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "mutation {",
  "  updateCharacter(",
  "```",
})
local arg_res = nil
provider:get_completions({ bufnr = test_arg_buf, cursor = { 4, 18 }, line = "  updateCharacter(" }, function(res)
  arg_res = res
end)
check(arg_res ~= nil and #arg_res.items > 0, "argument completions should return items")
local has_input_template = false
for _, it in ipairs(arg_res.items) do
  if it.label == "input: { ... }" then has_input_template = true end
end
check(has_input_template, "argument completion must offer 'input: { ... }' template snippet")
pcall(vim.api.nvim_buf_delete, test_arg_buf, { force = true })

-- 6j: Context resolution for Hurl variables { ... } block
local text_var_root = "mutation DoUpdate($input: UpdateCharacterInput!, $testId: ID) {\n  updateCharacter(input: $input) { id }\n}\n\nvariables {\n  "
local ctx_var_root = schema_mod.resolve_cursor_context(text_var_root, parsed)
check(ctx_var_root.context == "variables", "context must be variables")
check(ctx_var_root.var_depth == 1, "var_depth must be 1 at root of variables block")
check(ctx_var_root.op_variables ~= nil, "op_variables must be present")
check(ctx_var_root.op_variables.input ~= nil and ctx_var_root.op_variables.input.type_name == "UpdateCharacterInput", "input variable type must be UpdateCharacterInput")
check(ctx_var_root.op_variables.testId ~= nil and ctx_var_root.op_variables.testId.type_name == "ID", "testId variable type must be ID")

-- 6k: Completion at root of variables block offers "input": { ... }
local test_vroot_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_vroot_buf].filetype = "hurl"
vim.b[test_vroot_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
vim.api.nvim_buf_set_lines(test_vroot_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "mutation DoUpdate($input: UpdateCharacterInput!, $testId: ID) {",
  "  updateCharacter(input: $input) { id }",
  "}",
  "",
  "variables {",
  "  ",
  "}",
  "```",
})
local vroot_res = nil
provider:get_completions({ bufnr = test_vroot_buf, cursor = { 8, 2 }, line = "  " }, function(res)
  vroot_res = res
end)
check(vroot_res ~= nil and #vroot_res.items > 0, "variables root should return items")
local has_vroot_input_template = false
local has_vroot_testId = false
for _, it in ipairs(vroot_res.items) do
  if it.label == '"input": { ... }' then has_vroot_input_template = true end
  if it.label == '"testId":' then has_vroot_testId = true end
end
check(has_vroot_input_template, 'variables root must suggest \'"input": { ... }\'')
check(has_vroot_testId, 'variables root must suggest \'"testId":\'')
pcall(vim.api.nvim_buf_delete, test_vroot_buf, { force = true })

-- 6l: Completion inside nested input object in variables block
local test_vnest_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_vnest_buf].filetype = "hurl"
vim.b[test_vnest_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
vim.api.nvim_buf_set_lines(test_vnest_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "mutation DoUpdate($input: UpdateCharacterInput!) {",
  "  updateCharacter(input: $input) { id }",
  "}",
  "",
  "variables {",
  '  "input": {',
  "    ",
  "  }",
  "}",
  "```",
})
local vnest_res = nil
provider:get_completions({ bufnr = test_vnest_buf, cursor = { 9, 4 }, line = "    " }, function(res)
  vnest_res = res
end)
check(vnest_res ~= nil and #vnest_res.items > 0, "nested variables should return items")
local has_vnest_all = false
local has_vnest_name = false
for _, it in ipairs(vnest_res.items) do
  if it.label == "{ ...all fields }" then has_vnest_all = true end
  if it.label == '"name": [template]' then has_vnest_name = true end
end
check(has_vnest_all, "nested variables must suggest '{ ...all fields }'")
check(has_vnest_name, 'nested variables must suggest \'"name": [template]\'')
pcall(vim.api.nvim_buf_delete, test_vnest_buf, { force = true })

-- 6m: Value completion inside variables block
local test_vval_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_vval_buf].filetype = "hurl"
vim.b[test_vval_buf].hurl_graphql_endpoint = "https://rickandmortyapi.com/graphql"
vim.api.nvim_buf_set_lines(test_vval_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "mutation DoUpdate($input: UpdateCharacterInput!) {",
  "  updateCharacter(input: $input) { id }",
  "}",
  "",
  "variables {",
  '  "input": {',
  '    "name": ',
  "  }",
  "}",
  "```",
})
local vval_res = nil
provider:get_completions({ bufnr = test_vval_buf, cursor = { 9, 12 }, line = '    "name": ' }, function(res)
  vval_res = res
end)
check(vval_res ~= nil and #vval_res.items > 0, "variables value pos should return items")
local has_vval_empty_str = false
local has_vval_template = false
for _, it in ipairs(vval_res.items) do
  if it.label == '""' then has_vval_empty_str = true end
  if it.label == "{{...}}" then has_vval_template = true end
end
check(has_vval_empty_str, 'variables string value must suggest \'""\'')
check(has_vval_template, 'variables value must suggest \'{{...}}\'')
pcall(vim.api.nvim_buf_delete, test_vval_buf, { force = true })

-- 6n: Multi-request dynamic endpoint resolution
local test_multi_buf = vim.api.nvim_create_buf(false, false)
vim.bo[test_multi_buf].filetype = "hurl"
vim.api.nvim_buf_set_lines(test_multi_buf, 0, -1, false, {
  "POST https://api1.example.com/graphql",
  "```graphql",
  "query GetUsers { users { id } }",
  "```",
  "HTTP 200",
  "",
  "POST https://api2.example.com/graphql",
  "```graphql",
  "mutation AddPost { addPost { id } }",
  "```",
  "HTTP 200",
})
local cur_win = vim.api.nvim_get_current_win()
local old_buf = vim.api.nvim_win_get_buf(cur_win)
vim.api.nvim_win_set_buf(cur_win, test_multi_buf)

-- When cursor is at line 3 (entry 1)
vim.api.nvim_win_set_cursor(cur_win, { 3, 0 })
local ep1 = gql_mod.get_endpoint(test_multi_buf)
check(ep1 == "https://api1.example.com/graphql", "get_endpoint should resolve first entry endpoint when cursor is in entry 1")

-- When cursor is at line 9 (entry 2)
vim.api.nvim_win_set_cursor(cur_win, { 9, 0 })
local ep2 = gql_mod.get_endpoint(test_multi_buf)
check(ep2 == "https://api2.example.com/graphql", "get_endpoint should resolve second entry endpoint when cursor is in entry 2")

vim.api.nvim_win_set_buf(cur_win, old_buf)
pcall(vim.api.nvim_buf_delete, test_multi_buf, { force = true })


-- Cleanup
pcall(vim.api.nvim_buf_delete, test_buf, { force = true })
pcall(vim.api.nvim_buf_delete, test_info_buf, { force = true })

if #failures > 0 then
  error(("GraphQL test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("GraphQL test passed: %d assertions"):format(assertions))
