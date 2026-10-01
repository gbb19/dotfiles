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
              },
              type = {
                kind = "OBJECT",
                name = "Character",
              },
            },
          },
        },
        {
          name = "Characters",
          kind = "OBJECT",
          fields = {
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

-- Test 4: Endpoint detection
local test_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_lines(test_buf, 0, -1, false, {
  "POST https://rickandmortyapi.com/graphql",
  "```graphql",
  "query {",
  "  characters { results { name } }",
  "}",
  "```",
  "HTTP 200",
})

local detected_endpoint = gql_mod.get_endpoint(test_buf)
check(detected_endpoint == "https://rickandmortyapi.com/graphql", "get_endpoint should find GraphQL URL from buffer")

-- Test 5: Blink Completion inside vs outside ```graphql
local provider = completion_mod.new()

-- 5a: Outside GraphQL fence -> should return 0 items to avoid polluting Hurl completion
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

-- 5b: Inside GraphQL fence at root -> should return keywords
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

-- 5c: Inside GraphQL fence in selection context -> should return fields/queries
local select_ctx = {
  bufnr = test_buf,
  cursor = { 4, 2 },
  line = "  ",
}
local select_res = nil
provider:get_completions(select_ctx, function(res)
  select_res = res
end)
check(select_res ~= nil and #select_res.items > 0, "selection completions inside ```graphql should return items")

-- Cleanup
pcall(vim.api.nvim_buf_delete, test_buf, { force = true })

if #failures > 0 then
  error(("GraphQL test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("GraphQL test passed: %d assertions"):format(assertions))
