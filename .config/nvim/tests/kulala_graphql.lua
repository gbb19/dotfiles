local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local loaded, load_error = pcall(require, "plugins.kulala")
check(loaded, "Kulala configuration should load for GraphQL context tests: " .. tostring(load_error))

-- Keep schema-backed completion deterministic. Kulala's real cache belongs to
-- the user's active endpoint and can legitimately change independently of this
-- repository, so it must not be a test fixture.
local schema_fixture_dir = vim.fn.tempname()
vim.fn.mkdir(schema_fixture_dir, "p")
local schema_fixture = {
  data = {
    __schema = {
      queryType = { name = "Query" },
      mutationType = vim.NIL,
      subscriptionType = vim.NIL,
      types = {
        {
          kind = "OBJECT",
          name = "Query",
          fields = {
            {
              name = "dailyFrequentFailureCauses",
              type = { kind = "OBJECT", name = "DailyFrequentFailureCausesResult" },
            },
            {
              name = "dailyFailureOverview",
              type = { kind = "NON_NULL", ofType = { kind = "OBJECT", name = "DailyFailureOverview" } },
            },
          },
        },
        {
          kind = "OBJECT",
          name = "DailyFrequentFailureCausesResult",
          fields = {
            {
              name = "category",
              description = "Failure category documentation.",
              type = { kind = "NON_NULL", ofType = { kind = "ENUM", name = "FailureCategory" } },
            },
            { name = "error", type = { kind = "OBJECT", name = "FailureError" } },
            { name = "machineImpacted", type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "Int" } } },
          },
        },
        {
          kind = "OBJECT",
          name = "FailureError",
          fields = {
            { name = "errorCode", type = { kind = "NON_NULL", ofType = { kind = "SCALAR", name = "String" } } },
            { name = "descriptionEn", type = { kind = "SCALAR", name = "String" } },
          },
        },
        {
          kind = "OBJECT",
          name = "DailyFailureOverview",
          fields = {
            { name = "todayFailureCount", type = { kind = "SCALAR", name = "Int" } },
            { name = "todayFailurePercentage", type = { kind = "SCALAR", name = "Float" } },
            { name = "series", type = { kind = "LIST", ofType = { kind = "OBJECT", name = "DailyFailureSeries" } } },
          },
        },
        {
          kind = "OBJECT",
          name = "DailyFailureSeries",
          fields = {
            { name = "date", type = { kind = "SCALAR", name = "String" } },
            { name = "metrics", type = { kind = "OBJECT", name = "DailyFailureMetrics" } },
          },
        },
        {
          kind = "OBJECT",
          name = "DailyFailureMetrics",
          fields = {
            { name = "category", type = { kind = "ENUM", name = "MachineErrorType" } },
            { name = "count", type = { kind = "SCALAR", name = "Int" } },
            { name = "percentage", type = { kind = "SCALAR", name = "Float" } },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "DailyFailureOverviewInput",
          inputFields = {
            {
              name = "categories",
              type = {
                kind = "NON_NULL",
                ofType = {
                  kind = "LIST",
                  ofType = {
                    kind = "NON_NULL",
                    ofType = { kind = "ENUM", name = "MachineErrorType" },
                  },
                },
              },
            },
          },
        },
        {
          kind = "ENUM",
          name = "MachineErrorType",
          enumValues = {
            { name = "SOFTWARE" },
            { name = "HARDWARE" },
            { name = "INVENTORY" },
            { name = "OPERATION" },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "SweetnessLevelDistributionInput",
          inputFields = {
            { name = "date", type = { kind = "INPUT_OBJECT", name = "DateRangeInput" } },
            { name = "category", type = { kind = "ENUM", name = "SweetnessCategory" } },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "DateRangeInput",
          inputFields = {
            { name = "from", type = { kind = "SCALAR", name = "String" } },
            { name = "to", type = { kind = "SCALAR", name = "String" } },
          },
        },
        {
          kind = "ENUM",
          name = "SweetnessCategory",
          enumValues = {
            { name = "ALL" },
            { name = "COFFEE" },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "DailyMachineRefillFilter",
          inputFields = {
            { name = "refillType", type = { kind = "ENUM", name = "RefillType" } },
          },
        },
        {
          kind = "ENUM",
          name = "RefillType",
          enumValues = {
            { name = "FULL" },
            { name = "PARTIAL" },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "KittingRecommendationInput",
          inputFields = {
            { name = "averageCupSold", type = { kind = "INPUT_OBJECT", name = "AverageCupSoldInput" } },
          },
        },
        {
          kind = "INPUT_OBJECT",
          name = "AverageCupSoldInput",
          inputFields = {
            { name = "weekday", type = { kind = "SCALAR", name = "Int" } },
            { name = "weekend", type = { kind = "SCALAR", name = "Int" } },
          },
        },
      },
    },
  },
}
local schema_json = vim.json.encode(schema_fixture):gsub("'", "''")
local other_schema_json = vim.json.encode({
  data = {
    __schema = {
      types = {
        {
          kind = "ENUM",
          name = "SweetnessCategory",
          enumValues = { { name = "OTHER_ONLY" } },
        },
      },
    },
  },
}):gsub("'", "''")
local fixture_result = vim.system({ "sqlite3", vim.fs.joinpath(schema_fixture_dir, "kulala.db") }, {
  stdin = "CREATE TABLE graphql_schemas (host TEXT PRIMARY KEY, schema_json TEXT NOT NULL, updated_at TEXT);"
    .. "INSERT INTO graphql_schemas VALUES ('fixture', '"
    .. schema_json
    .. "', datetime('now'));"
    .. "INSERT INTO graphql_schemas VALUES ('other.example', '"
    .. other_schema_json
    .. "', 'same-revision');",
  text = true,
}):wait()
check(fixture_result.code == 0, "GraphQL schema fixture should be created: " .. tostring(fixture_result.stderr))
local bridge = require("kulala.cmd.kulala_core_bridge")
local original_effective_data_dir = bridge.effective_data_dir
bridge.effective_data_dir = function() return schema_fixture_dir end
local original_process_url = vim.env.URL
vim.env.URL = "http://fixture/graphql"

local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(source)
vim.api.nvim_buf_set_name(source, "/tmp/kulala-graphql-context.http")
vim.bo[source].filetype = "http"
vim.api.nvim_buf_set_lines(source, 0, -1, false, {
  "### Query",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyFrequentFailureCauses {",
  "  dailyFrequentFailureCauses {",
  "    category",
  "    error {",
  "      errorCode",
  "      descriptionEn",
  "      ",
  "    }",
  "    ",
  "  }",
  "}",
})
pcall(vim.treesitter.start, source)
vim.wait(200)

local graphql = require("plugins.kulala.graphql")
local original_schema_ttl = vim.g.kulala_graphql_schema_ttl_ms
graphql.refresh_schema(source, function() end)
vim.wait(1000, function()
  return graphql._test.schema_type_info("SweetnessCategory", source) ~= nil
end)
check(
  graphql.is_context(source, 9, 6),
  "embedded GraphQL HTTP buffers should expose completion context after Tree-sitter injection starts"
)
local other_source = vim.api.nvim_create_buf(false, true)
vim.bo[other_source].filetype = "http"
vim.api.nvim_buf_set_lines(other_source, 0, -1, false, {
  "### Other",
  "GRAPHQL https://other.example/graphql HTTP/1.1",
  "",
  "query Other {",
  "  __typename",
  "}",
})
graphql.refresh_schema(other_source, function() end)
check(
  vim.wait(1000, function()
    return graphql._test.schema_type_info("SweetnessCategory", other_source) ~= nil
  end),
  "GraphQL schema loads should be scoped to the second endpoint"
)
local other_category = graphql._test.schema_type_info("SweetnessCategory", other_source)
local fixture_category = graphql._test.schema_type_info("SweetnessCategory", source)
check(other_category and other_category.enumValues[1].name == "OTHER_ONLY", "second endpoint should retain its conflicting type")
check(fixture_category and fixture_category.enumValues[1].name == "ALL", "first endpoint should not be overwritten by the second schema")
local updated_other_schema_json = vim.json.encode({
  data = {
    __schema = {
      types = {
        {
          kind = "ENUM",
          name = "SweetnessCategory",
          enumValues = { { name = "OTHER_UPDATED" } },
        },
      },
    },
  },
}):gsub("'", "''")
local update_result = vim.system({ "sqlite3", vim.fs.joinpath(schema_fixture_dir, "kulala.db") }, {
  stdin = "UPDATE graphql_schemas SET schema_json = '"
    .. updated_other_schema_json
    .. "', updated_at = 'same-revision' WHERE host = 'other.example';",
  text = true,
}):wait()
check(update_result.code == 0, "second endpoint schema update should succeed")
local latest_other_schema_json = vim.json.encode({
  data = {
    __schema = {
      types = {
        {
          kind = "ENUM",
          name = "SweetnessCategory",
          enumValues = { { name = "OTHER_UPDATED_AGAIN" } },
        },
      },
    },
  },
}):gsub("'", "''")
local second_update_result = vim.system({ "sqlite3", vim.fs.joinpath(schema_fixture_dir, "kulala.db") }, {
  stdin = "UPDATE graphql_schemas SET schema_json = '"
    .. latest_other_schema_json
    .. "', updated_at = 'same-revision' WHERE host = 'other.example';",
  text = true,
}):wait()
check(second_update_result.code == 0, "same-second endpoint schema update should succeed")
-- The Kulala download path emits this event after a successful schema write;
-- endpoint listeners must invalidate only the updated host.
vim.api.nvim_exec_autocmds("User", {
  pattern = "KulalaGraphQLSchemaUpdated",
  modeline = false,
  data = { host = "other.example" },
})
check(graphql._test.schema_type_info("SweetnessCategory", other_source) == nil, "GraphQL schema update event should invalidate only its endpoint")
check(graphql._test.schema_type_info("SweetnessCategory", source).enumValues[1].name == "ALL", "GraphQL schema update event should preserve other endpoint caches")
local shorthand = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(shorthand, "/tmp/kulala-graphql-shorthand.http")
vim.bo[shorthand].filetype = "http"
vim.api.nvim_buf_set_lines(shorthand, 0, -1, false, {
  "### test 3",
  "GRAPHQL {{URL}}",
  "",
  "query tes {",
  "  ",
  "}",
})
check(
  graphql.is_context(shorthand, 4, 2),
  "GraphQL completion should support shorthand GRAPHQL URLs without HTTP/1.1"
)
local parent_lines, parent_position = graphql.build_probe(source, 11, 4)
local parent_probe = table.concat(parent_lines or {}, "\n")
check(type(parent_lines) == "table", "parent GraphQL selection should produce a completion probe")
check(
  parent_probe:find("dailyFrequentFailureCauses {", 1, true) ~= nil,
  "parent probe should preserve the field path"
)
check(
  parent_probe:find("error {", 1, true) == nil,
  "parent probe must remove a previously closed nested selection"
)
check(parent_position and parent_position.line > 0, "parent probe should expose an LSP cursor position")

local nested_lines = graphql.build_probe(source, 9, 6)
local nested_probe = table.concat(nested_lines or {}, "\n")
check(
  nested_probe:find("dailyFrequentFailureCauses {", 1, true) ~= nil
    and nested_probe:find("error {", 1, true) ~= nil,
  "nested probe should preserve every active GraphQL field ancestor"
)

local cached_output_done, cached_output_items = false, nil
graphql.cached_request(source, 11, 4, function(items)
  cached_output_items = items
  cached_output_done = true
end)
check(vim.wait(1000, function() return cached_output_done end), "cached output-field completion should finish")
local cached_output_labels = vim.tbl_map(function(item) return item.label end, cached_output_items or {})
check(vim.tbl_contains(cached_output_labels, "category"), "cached output fields should resolve from the query root")
check(
  not vim.tbl_contains(cached_output_labels, "descriptionEn"),
  "cached parent output fields should not leak fields from a nested selection"
)

local daily_overview = vim.api.nvim_create_buf(false, true)
vim.bo[daily_overview].filetype = "http"
vim.api.nvim_buf_set_lines(daily_overview, 0, -1, false, {
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyFailureOverview($input: DailyFailureOverviewInput!) {",
  "  dailyFailureOverview(input: $input) {",
  "    todayFailureCount",
  "    todayFailurePercentage",
  "    series {",
  "      date",
  "      metrics {",
  "        category",
  "        count",
  "        percentage",
  "      }",
  "    }",
  "  }",
  "}",
  "",
  "{",
  '  "input": {',
  '    "categories": [',
  '      "SOFTWARE",',
  "      ",
  "    ]",
  "  }",
  "}",
})

check(
  graphql._test.field_name(daily_overview, 3, 2) == "dailyFailureOverview",
  "K should identify a root GraphQL field when the cursor is on its first character"
)
check(
  graphql._test.field_name(daily_overview, 4, 4) == "todayFailureCount",
  "K should identify a scalar GraphQL field when the cursor is on its first character"
)

local after_series_lines, _, after_series_context = graphql.build_probe(daily_overview, 13, 5)
local after_series_probe = table.concat(after_series_lines or {}, "\n")
check(
  after_series_context
    and #after_series_context.fields == 1
    and after_series_context.fields[1]:find("dailyFailureOverview", 1, true) ~= nil,
  "cursor immediately after the closing series brace should return to the parent selection"
)
check(
  after_series_probe:find("series {", 1, true) == nil,
  "completion probe after a closing brace must not retain the closed series selection"
)
local after_series_done, after_series_items = false, nil
graphql.cached_request(daily_overview, 13, 5, function(items)
  after_series_items = items
  after_series_done = true
end)
check(vim.wait(1000, function() return after_series_done end), "parent completion after series should finish")
local after_series_labels = vim.tbl_map(function(item) return item.label end, after_series_items or {})
check(vim.tbl_contains(after_series_labels, "todayFailureCount"), "parent completion should include todayFailureCount")
check(not vim.tbl_contains(after_series_labels, "date"), "parent completion should not include the closed series fields")

local array_lines, _, array_context = graphql.build_probe(daily_overview, 21, 6)
local array_probe = table.concat(array_lines or {}, "\n")
check(type(array_lines) == "table", "enum array value position should produce a completion probe")
check(
  array_context
    and array_context.is_array_value == true
    and array_context.type_name == "DailyFailureOverviewInput"
    and array_context.input_field == "categories",
  "enum array value should resolve its parent input type and categories field"
)
check(array_probe:find("categories: [ ", 1, true) ~= nil, "enum array probe should complete inside a GraphQL list")
local array_done, array_items = false, nil
graphql.cached_request(daily_overview, 21, 6, function(items)
  array_items = items
  array_done = true
end)
check(vim.wait(1000, function() return array_done end), "cached enum array completion should finish")
local array_labels = vim.tbl_map(function(item) return item.label end, array_items or {})
check(vim.tbl_contains(array_labels, "SOFTWARE"), "enum array completion should include SOFTWARE")
check(vim.tbl_contains(array_labels, "HARDWARE"), "enum array completion should include HARDWARE")
check(array_items and array_items[1].insertText == '"SOFTWARE"', "blank enum array entries should insert JSON quotes")

vim.api.nvim_buf_set_lines(daily_overview, 21, 22, false, { '      ""' })
local quoted_array_done, quoted_array_items = false, nil
graphql.cached_request(daily_overview, 21, 7, function(items)
  quoted_array_items = items
  quoted_array_done = true
end)
check(vim.wait(1000, function() return quoted_array_done end), "quoted enum array completion should finish")
check(
  quoted_array_items and quoted_array_items[1].insertText == "SOFTWARE",
  "completion inside existing JSON quotes should insert only the enum name"
)

local daily_hover_lines
local daily_hover_options
local original_daily_preview = vim.lsp.util.open_floating_preview
vim.lsp.util.open_floating_preview = function(lines, _, options)
  daily_hover_lines = lines
  daily_hover_options = options
  return 0, 0
end
vim.api.nvim_set_current_buf(daily_overview)
vim.api.nvim_win_set_cursor(0, { 4, 2 })
graphql.hover()
local daily_root_hover = table.concat(daily_hover_lines or {}, "\n")
check(
  daily_root_hover:find("dailyFailureOverview", 1, true) ~= nil
    and daily_root_hover:find("DailyFailureOverview", 1, true) ~= nil,
  "K on the first character of a root field should show its cached schema type"
)

daily_hover_lines = nil
vim.api.nvim_win_set_cursor(0, { 5, 4 })
graphql.hover()
local daily_scalar_hover = table.concat(daily_hover_lines or {}, "\n")
check(
  daily_scalar_hover:find("todayFailureCount", 1, true) ~= nil
    and daily_scalar_hover:find("Int", 1, true) ~= nil,
  "K on the first character of a scalar field should show its cached schema type"
)
check(daily_hover_options and daily_hover_options.focusable == false, "cached GraphQL hover should not steal focus")
vim.lsp.util.open_floating_preview = original_daily_preview
vim.api.nvim_set_current_buf(source)
vim.api.nvim_buf_delete(daily_overview, { force = true })

local variables = vim.api.nvim_create_buf(false, true)
vim.bo[variables].filetype = "http"
vim.api.nvim_buf_set_lines(variables, 0, -1, false, {
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyMachineRefillSummary($filter: DailyMachineRefillFilter) {",
  "  dailyMachineRefillSummary(filter: $filter) {",
  "    machineCriteriaToday",
  "  }",
  "}",
  "",
  '{ "filter": { "refillType": "FULL" } }',
})
local header_lines, _, header_context = graphql.build_probe(variables, 2, 35)
check(type(header_lines) == "table", "query header with variables should produce a completion probe")
check(
  header_context and header_context.is_header == true and not header_context.is_json_variable,
  "query header with variable definition should produce header context, not JSON variable context"
)

local header_completion_done, header_completion_items = false, nil
graphql.cached_request(variables, 2, 40, function(items)
  header_completion_items = items
  header_completion_done = true
end)
check(
  vim.wait(1000, function() return header_completion_done end),
  "GraphQL variable-definition completion should finish"
)
local header_completion_labels = vim.tbl_map(function(item) return item.label end, header_completion_items or {})
check(
  vim.tbl_contains(header_completion_labels, "DailyMachineRefillFilter"),
  "GraphQL variable-definition completion should include input object types"
)
check(
  not vim.tbl_contains(header_completion_labels, "dailyFrequentFailureCauses"),
  "GraphQL variable-definition completion must not return root selection fields"
)

local variable_lines_top, _, variable_context_top = graphql.build_probe(variables, 8, 2)
check(type(variable_lines_top) == "table", "JSON variables top level position should produce probe")
check(
  variable_context_top and variable_context_top.json_depth == 1 and variable_context_top.is_json_variable == true,
  "JSON variable top level position should identify json_depth == 1"
)

local variable_lines_key, _, variable_context_key = graphql.build_probe(variables, 8, 14)
check(type(variable_lines_key) == "table", "JSON variables key position should produce a GraphQL variable probe")
check(
  variable_context_key and variable_context_key.input_field == nil and variable_context_key.json_depth == 2,
  "JSON variable object key position should have json_depth == 2 and input_field == nil"
)

local variable_lines_enum, _, variable_context_enum = graphql.build_probe(variables, 8, 30)
check(type(variable_lines_enum) == "table", "JSON variables enum value position should produce a GraphQL variable probe")
check(
  variable_context_enum and variable_context_enum.input_field == "refillType" and variable_context_enum.is_json_variable == true,
  "JSON variable enum value position should identify the enum input field"
)
local enum_probe = table.concat(variable_lines_enum or {}, "\n")
check(enum_probe:find("refillType: ", 1, true) ~= nil, "enum probe should place the cursor at the enum field value")
vim.api.nvim_buf_delete(variables, { force = true })

local sweetness = vim.api.nvim_create_buf(false, true)
vim.bo[sweetness].filetype = "http"
vim.api.nvim_buf_set_lines(sweetness, 0, -1, false, {
  "### sweetnessLevelDistribution",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query SweetnessLevelDistribution($input: SweetnessLevelDistributionInput!) {",
  "  sweetnessLevelDistribution(input: $input) { sweetnessLevel }",
  "}",
  "",
  "{",
  '  "input": {',
  '    "date": {',
  '      "from": "2026-05-08",',
  '      "to": "2026-08-04"',
  "    },",
  '    "category": ""',
  "  }",
  "}",
})
local _, _, sweetness_date_ctx = graphql.build_probe(sweetness, 10, 14)
check(
  sweetness_date_ctx and sweetness_date_ctx.type_name == "DateRangeInput",
  "sweetness date value should resolve to the nested DateRangeInput type"
)
local _, _, sweetness_category_ctx = graphql.build_probe(sweetness, 13, 17)
check(
  sweetness_category_ctx
    and sweetness_category_ctx.type_name == "SweetnessLevelDistributionInput"
    and sweetness_category_ctx.input_field == "category",
  "sweetness category should resolve against the parent input after date closes"
)
check(sweetness_category_ctx.value_quoted == true, "sweetness category should detect the empty JSON string value")
local category_client = {
  id = 9003,
  name = "kulala-core-lsp",
  supports_method = function() return true end,
  request = function(self, method, params, cb)
    cb(nil, { items = {} })
    return true, 1
  end,
  cancel_request = function() end,
}
local saved_get_clients = vim.lsp.get_clients
local saved_attach_client = vim.lsp.buf_attach_client
vim.lsp.get_clients = function() return { category_client } end
vim.lsp.buf_attach_client = function() return true end

-- A normal completion request must notice a schema DB update even when an
-- endpoint already has a cached schema. This exercises the production caller
-- path rather than invoking refresh_schema directly.
local other_request_done, other_request_error
graphql.request(other_source, 4, 4, function(err)
  other_request_error = err
  other_request_done = true
end)
check(vim.wait(1000, function()
  local updated = graphql._test.schema_type_info("SweetnessCategory", other_source)
  return other_request_done and updated and updated.enumValues[1].name == "OTHER_UPDATED_AGAIN"
end), "normal GraphQL completion should refresh a same-revision schema update")
check(other_request_error == nil, "normal GraphQL completion should preserve the LSP response")

-- A same-size/same-metadata write must still be observed through a normal
-- completion request. Freeze the stat view and set the bounded fallback TTL
-- to zero so this test exercises the asynchronous SQLite read rather than a
-- direct refresh helper.
local ttl_schema_json = vim.json.encode({
  data = {
    __schema = {
      types = {
        {
          kind = "ENUM",
          name = "SweetnessCategory",
          enumValues = { { name = "OTHER_REVISED" } },
        },
      },
    },
  },
}):gsub("'", "''")
local schema_db_path = vim.fs.joinpath(schema_fixture_dir, "kulala.db")
local saved_fs_stat = vim.uv.fs_stat
local frozen_stats = {
  [schema_db_path] = saved_fs_stat(schema_db_path),
  [schema_db_path .. "-wal"] = saved_fs_stat(schema_db_path .. "-wal"),
}
local frozen_revision = graphql._test.schema_file_revision(schema_db_path)
vim.uv.fs_stat = function(path)
  if path == schema_db_path or path == schema_db_path .. "-wal" then return frozen_stats[path] end
  return saved_fs_stat(path)
end
vim.g.kulala_graphql_schema_ttl_ms = 0
local ttl_update_result = vim.system({ "sqlite3", schema_db_path }, {
  stdin = "UPDATE graphql_schemas SET schema_json = '"
    .. ttl_schema_json
    .. "', updated_at = 'same-revision' WHERE host = 'other.example';",
  text = true,
}):wait()
check(ttl_update_result.code == 0, "same-size GraphQL schema revision should succeed")
check(graphql._test.schema_file_revision(schema_db_path) == frozen_revision, "TTL fixture should keep filesystem revision metadata unchanged")
local ttl_request_done = false
graphql.request(other_source, 4, 4, function(err)
  ttl_request_done = true
end)
check(vim.wait(1000, function()
  local revised = graphql._test.schema_type_info("SweetnessCategory", other_source)
  return ttl_request_done and revised and revised.enumValues[1].name == "OTHER_REVISED"
end), "normal completion should observe a same-metadata schema content update")
vim.uv.fs_stat = saved_fs_stat
vim.g.kulala_graphql_schema_ttl_ms = 60000

-- Missing and failing endpoint loads are memoized for the TTL window. Two
-- normal callers should share one SQLite attempt rather than hammering the
-- database on every completion/hover request.
local original_system = vim.system
local sqlite_attempts = 0
local sqlite_transport_ok = true
local error_root = vim.fn.tempname()
vim.fn.mkdir(error_root, "p")
local error_db = vim.fs.joinpath(error_root, "kulala.db")
vim.fn.mkdir(error_db, "p")
vim.system = function(command, options, callback)
  if command[1] == "sqlite3" then
    sqlite_attempts = sqlite_attempts + 1
    sqlite_transport_ok = sqlite_transport_ok
      and not vim.tbl_contains(command, "-json")
      and vim.tbl_contains(command, "-batch")
      and vim.tbl_contains(command, "-bail")
      and vim.tbl_contains(command, "-readonly")
      and vim.tbl_contains(command, "-noheader")
      and vim.tbl_contains(command, "-list")
    if vim.tbl_contains(command, error_db) then
      vim.schedule(function() callback({ code = 1, stderr = "fixture sqlite error" }) end)
      return { kill = function() end }
    end
  end
  return original_system(command, options, callback)
end
local function endpoint_buffer(host, name)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].filetype = "http"
  vim.api.nvim_buf_set_name(bufnr, vim.fs.joinpath(schema_fixture_dir, name .. ".http"))
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    "GRAPHQL https://" .. host .. "/graphql HTTP/1.1",
    "",
    "query Endpoint {",
    "  __typename",
    "}",
  })
  return bufnr
end
local missing_source = endpoint_buffer("missing.example", "missing")
local missing_done = 0
graphql.request(missing_source, 3, 2, function() missing_done = missing_done + 1 end)
check(vim.wait(1000, function() return missing_done == 1 end), "missing GraphQL endpoint should complete its first fallback request")
graphql.request(missing_source, 3, 2, function() missing_done = missing_done + 1 end)
check(vim.wait(1000, function() return missing_done == 2 end), "missing GraphQL endpoint should complete its memoized fallback request")
check(sqlite_attempts == 1, "missing GraphQL endpoint should not hammer SQLite inside its TTL (attempts=" .. tostring(sqlite_attempts) .. ")")

local error_source = endpoint_buffer("error.example", "error")
local error_done = 0
local original_data_dir = bridge.effective_data_dir
bridge.effective_data_dir = function() return error_root end
graphql.request(error_source, 3, 2, function() error_done = error_done + 1 end)
check(vim.wait(1000, function() return error_done == 1 end), "failing GraphQL endpoint should complete its first fallback request")
graphql.request(error_source, 3, 2, function() error_done = error_done + 1 end)
check(vim.wait(1000, function() return error_done == 2 end), "failing GraphQL endpoint should complete its memoized fallback request")
check(sqlite_attempts == 2, "failing GraphQL endpoint should not hammer SQLite inside its TTL (attempts=" .. tostring(sqlite_attempts) .. ")")
check(sqlite_transport_ok, "GraphQL schema loads should use deterministic read-only sqlite output")
bridge.effective_data_dir = original_data_dir
vim.system = original_system
vim.g.kulala_graphql_schema_ttl_ms = original_schema_ttl
vim.api.nvim_buf_delete(missing_source, { force = true })
vim.api.nvim_buf_delete(error_source, { force = true })
vim.fn.delete(error_root, "rf")

local category_items
graphql.request(sweetness, 13, 17, function(err, response)
  check(err == nil, "sweetness category completion request should succeed")
  category_items = response and response.items
end)
check(vim.wait(1000, function() return category_items ~= nil end), "schema refresh should complete before category assertions")
local category_labels = vim.tbl_map(function(item) return item.label end, category_items or {})
check(vim.tbl_contains(category_labels, "ALL"), "sweetness category completion should include ALL")
check(vim.tbl_contains(category_labels, "COFFEE"), "sweetness category completion should include COFFEE")
check(category_items and category_items[1] and category_items[1].insertText == "ALL", "sweetness category should insert inside JSON quotes")
vim.lsp.get_clients = saved_get_clients
vim.lsp.buf_attach_client = saved_attach_client
vim.api.nvim_buf_delete(sweetness, { force = true })
vim.api.nvim_buf_delete(other_source, { force = true })

local user_scenario = vim.api.nvim_create_buf(false, true)
vim.bo[user_scenario].filetype = "http"
vim.api.nvim_buf_set_lines(user_scenario, 0, -1, false, {
  "### dailymachinerefillsummary_daily_machine_refill",
  "",
  "# @name dailymachinerefillsummary_daily_machine_refill",
  "# Bruno response examples (body only):",
  "# - example: examples/Penstock/v1/Dashboard/dailyMachineRefillSummary (daily machine refill)/example.json",
  "",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query DailyMachineRefillSummary($filter: DailyMachineRefillFilter) {",
  "  dailyMachineRefillSummary(filter: $filter) {",
  "    machineCriteriaToday",
  "    machineCriteria30Days {",
  "      date",
  "      number",
  "    }",
  "    machinePlanToday",
  "    machinePlan30Days {",
  "      date",
  "      number",
  "    }",
  "    machineRefilledToday",
  "    machineRefilled30Days {",
  "      date",
  "      number",
  "    }",
  "  }",
  "}",
  "",
  '{ "filter": { "refillType": "FULL" } }',
})

local u_header_lines, _, u_header_ctx = graphql.build_probe(user_scenario, 8, 35)
check(type(u_header_lines) == "table", "Bruno GraphQL header with comments should produce a completion probe")
check(
  u_header_ctx and u_header_ctx.is_header == true and not u_header_ctx.is_json_variable,
  "Bruno GraphQL header should produce header context"
)

local u_json_key_lines, _, u_json_key_ctx = graphql.build_probe(user_scenario, 28, 14)
check(type(u_json_key_lines) == "table", "Bruno JSON variables key position should produce probe")
check(
  u_json_key_ctx and u_json_key_ctx.is_json_variable == true and u_json_key_ctx.input_field == nil,
  "Bruno JSON variables key position should have input_field == nil"
)

local u_json_enum_lines, _, u_json_enum_ctx = graphql.build_probe(user_scenario, 28, 30)
check(type(u_json_enum_lines) == "table", "Bruno JSON variables enum position should produce probe")
check(
  u_json_enum_ctx and u_json_enum_ctx.is_json_variable == true and u_json_enum_ctx.input_field == "refillType",
  "Bruno JSON variables enum position should identify refillType input_field"
)

local test_client = {
  id = 9002,
  name = "kulala-core-lsp",
  flags = {},
  offset_encoding = "utf-8",
  supports_method = function() return true end,
  request = function(self, method, params, cb)
    local scratch = vim.uri_to_bufnr(params.textDocument.uri)
    local probe = table.concat(vim.api.nvim_buf_get_lines(scratch, 0, -1, false), "\n")
    local items = probe:find("refillType:", 1, true) and {
      { label = '"FULL"', detail = "RefillType" },
      { label = '"PARTIAL"', detail = "RefillType" },
    } or {}
    cb(nil, { items = items })
    return true, 1
  end,
  cancel_request = function() end,
}
local orig_get_clients = vim.lsp.get_clients
local orig_attach = vim.lsp.buf_attach_client
vim.lsp.get_clients = function() return { test_client } end
vim.lsp.buf_attach_client = function() return true end

local top_res_items
graphql.request(user_scenario, 28, 2, function(err, res)
  check(err == nil, "top-level JSON variable completion request should succeed")
  top_res_items = res and res.items
end)
check(
  top_res_items and top_res_items[1] and top_res_items[1].label == '"filter"' and top_res_items[1].insertText == '"filter": {\n  $0\n}',
  "top-level JSON variable completion should suggest quoted variable name with object snippet"
)

local key_res_items
graphql.request(user_scenario, 28, 14, function(err, res)
  check(err == nil, "JSON object key completion request should succeed")
  key_res_items = res and res.items
end)
check(
  key_res_items and key_res_items[1] and key_res_items[1].label == '"refillType"' and key_res_items[1].insertText == '"refillType": ',
  "JSON object key completion should suggest quoted field name with colon suffix"
)

local enum_res_items
graphql.request(user_scenario, 28, 30, function(err, res)
  check(err == nil, "JSON enum value completion request should succeed")
  enum_res_items = res and res.items
end)
local enum_labels = vim.tbl_map(function(it) return it.label end, enum_res_items or {})
check(vim.tbl_contains(enum_labels, "FULL"), "JSON enum completion should expose an unquoted enum label")
check(
  enum_res_items and enum_res_items[1] and enum_res_items[1].insertText == "FULL",
  "JSON enum completion should insert the value inside the existing quotes"
)

vim.lsp.get_clients = orig_get_clients
vim.lsp.buf_attach_client = orig_attach

local hover_preview_lines
local orig_floating_preview = vim.lsp.util.open_floating_preview
vim.lsp.util.open_floating_preview = function(lines, _, _)
  hover_preview_lines = lines
  return 0, 0
end

vim.api.nvim_set_current_buf(user_scenario)
vim.api.nvim_win_set_buf(0, user_scenario)
vim.api.nvim_win_set_cursor(0, { 29, 4 }) -- cursor on "filter"
graphql.hover()
local hover_filter = table.concat(hover_preview_lines or {}, "\n")
check(
  hover_filter:find("Variable", 1, true) ~= nil and hover_filter:find("DailyMachineRefillFilter", 1, true) ~= nil,
  "K on variable name should display variable type hover documentation"
)

vim.api.nvim_win_set_cursor(0, { 29, 16 }) -- cursor on "refillType"
graphql.hover()
local hover_refill = table.concat(hover_preview_lines or {}, "\n")
check(
  hover_refill:find("Field `refillType`", 1, true) ~= nil and hover_refill:find("RefillType", 1, true) ~= nil,
  "K on input field name should display field type and enum hover documentation"
)

local nil_items = graphql.items({
  { label = "testItem", detail = vim.NIL, documentation = vim.NIL },
})
check(#nil_items == 1, "M.items should preserve valid items")
check(nil_items[1].detail == nil, "M.items should strip vim.NIL detail")
check(nil_items[1].documentation == nil, "M.items should strip vim.NIL documentation")

local multivar_buf = vim.api.nvim_create_buf(false, true)
vim.bo[multivar_buf].filetype = "http"
vim.api.nvim_buf_set_lines(multivar_buf, 0, -1, false, {
  "### multivar_test",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query MultiVarTest($filter: DailyMachineRefillFilter, $date: String, $limit: Int) {",
  "  dailyMachineRefillSummary(filter: $filter) { machineCriteriaToday }",
  "}",
  "",
  "{ }",
})

vim.lsp.get_clients = function() return { test_client } end
vim.lsp.buf_attach_client = function() return true end
local multivar_items
graphql.request(multivar_buf, 7, 2, function(err, res)
  check(err == nil, "multivar completion request should succeed")
  multivar_items = res and res.items
end)
check(
  multivar_items and #multivar_items == 3,
  "top-level completion should offer all declared query variables"
)
vim.lsp.get_clients = function() return { test_client } end
vim.lsp.buf_attach_client = function() return true end

local nested_buf = vim.api.nvim_create_buf(false, true)
vim.bo[nested_buf].filetype = "http"
vim.api.nvim_buf_set_lines(nested_buf, 0, -1, false, {
  "### nested_object_test",
  "GRAPHQL {{URL}} HTTP/1.1",
  "",
  "query NestedTest($input: KittingRecommendationInput) {",
  "  recommendations(input: $input) { id }",
  "}",
  "",
  '{ "input": { "averageCupSold":  } }',
})

local nested_items
graphql.request(nested_buf, 7, 30, function(err, res)
  check(err == nil, "nested input object completion request should succeed")
  nested_items = res and res.items
end)
local n_labels = vim.tbl_map(function(it) return it.label end, nested_items or {})
check(vim.tbl_contains(n_labels, '"weekday"'), "nested input object completion should include 'weekday'")
check(vim.tbl_contains(n_labels, '"weekend"'), "nested input object completion should include 'weekend'")

vim.lsp.get_clients = orig_get_clients
vim.lsp.util.open_floating_preview = orig_floating_preview
vim.api.nvim_buf_delete(nested_buf, { force = true })
vim.api.nvim_buf_delete(multivar_buf, { force = true })
vim.api.nvim_buf_delete(user_scenario, { force = true })

-- The first completion in a project must wait for asynchronous environment
-- discovery. Blink may also cancel that completion while it is still waiting.
local environment = require("plugins.kulala.environment")
local completion_source = require("plugins.kulala.completion").new()
local original_with_active = environment.with_active
local original_graphql_request = graphql.request
local original_cached_request = graphql.cached_request
local activate_completion
local completion_requests = 0
local completion_request_cancelled = false
environment.with_active = function(bufnr, callback)
  check(bufnr == source, "GraphQL source should activate the environment for its own buffer")
  activate_completion = callback
end
graphql.request = function(bufnr, row, column)
  completion_requests = completion_requests + 1
  check(bufnr == source and row == 11 and column == 4, "environment-ready completion should preserve its context")
  return function() completion_request_cancelled = true end
end
graphql.cached_request = function(_, _, _, callback)
  callback(nil)
  return function() end
end

local cancel_waiting = completion_source:get_completions({
  bufnr = source,
  cursor = { 12, 4 },
  trigger = { kind = "keyword", initial_kind = "keyword" },
}, function() end)
check(completion_requests == 0, "GraphQL completion should wait for environment discovery")
cancel_waiting()
activate_completion()
check(completion_requests == 0, "a cancelled completion should not start after environment discovery")

completion_source:get_completions({
  bufnr = source,
  cursor = { 12, 4 },
  trigger = { kind = "keyword", initial_kind = "keyword" },
}, function() end)
activate_completion()
check(completion_requests == 1, "GraphQL completion should start after its environment is active")
local cancel_running = completion_source:get_completions({
  bufnr = source,
  cursor = { 12, 4 },
  trigger = { kind = "keyword", initial_kind = "keyword" },
}, function() end)
activate_completion()
check(completion_requests == 2, "subsequent environment-ready completions should start normally")
cancel_running()
check(completion_request_cancelled, "Blink cancellation should cancel an active GraphQL request")
environment.with_active = original_with_active
graphql.request = original_graphql_request
graphql.cached_request = original_cached_request

local original_get_clients = vim.lsp.get_clients
local original_attach = vim.lsp.buf_attach_client
local original_preview = vim.lsp.util.open_floating_preview
local request_count = 0
local attached_scratch
local preview_lines
local preview_options
local fake_client = {
  id = 9001,
  name = "kulala-core-lsp",
}

function fake_client:supports_method(method)
  return method == "textDocument/completion"
end

function fake_client:request(method, params, callback)
  request_count = request_count + 1
  check(method == "textDocument/completion", "GraphQL integration should request completion, not hover")
  local scratch = vim.uri_to_bufnr(params.textDocument.uri)
  local probe = table.concat(vim.api.nvim_buf_get_lines(scratch, 0, -1, false), "\n")
  local items
  if probe:find("error {", 1, true) then
    items = {
      { label = "descriptionEn", detail = "String" },
      { label = "errorCode", detail = "String!" },
    }
  else
    items = {
      {
        label = "category",
        detail = "FailureCategory!",
        documentation = { kind = "markdown", value = "Failure category documentation." },
        textEdit = {
          newText = "category",
          range = {
            start = { line = 0, character = 0 },
            ["end"] = { line = 0, character = 0 },
          },
        },
        additionalTextEdits = {},
      },
      { label = "error", detail = "FailureError" },
      { label = "machineImpacted", detail = "Int!" },
    }
  end
  callback(nil, { isIncomplete = false, items = items })
  return true, request_count
end

function fake_client:cancel_request() end

vim.lsp.get_clients = function(opts)
  if opts and opts.bufnr == source then return { fake_client } end
  return {}
end
vim.lsp.buf_attach_client = function(bufnr, client_id)
  if client_id == fake_client.id then attached_scratch = bufnr end
  return true
end

local parent_items
graphql.request(source, 11, 4, function(error, response)
  check(error == nil, "context-correct parent completion should succeed")
  parent_items = graphql.items(response)
end)
check(attached_scratch ~= nil, "completion should use a synthetic HTTP scratch buffer")
check(parent_items and #parent_items == 3, "parent completion should return only parent fields")
check(
  vim.tbl_contains(vim.tbl_map(function(item) return item.label end, parent_items), "category"),
  "parent completion should contain category"
)
check(
  not vim.tbl_contains(vim.tbl_map(function(item) return item.label end, parent_items), "descriptionEn"),
  "parent completion should not leak fields from the closed error selection"
)
check(
  parent_items
    and parent_items[1]
    and parent_items[1].textEdit == nil
    and parent_items[1].additionalTextEdits == nil,
  "synthetic scratch edit ranges must be removed before returning completion items"
)
check(
  attached_scratch and not vim.api.nvim_buf_is_valid(attached_scratch),
  "synthetic completion scratch should be deleted after the response"
)

-- Exercise the complete Blink custom-source path. Direct graphql.request
-- coverage cannot detect a late result which Blink receives but never opens.
vim.api.nvim_set_current_buf(source)
vim.api.nvim_win_set_cursor(0, { 12, 4 })
require("plugins.lsp")
local blink = require("blink.cmp")
local blink_trigger = require("blink.cmp.completion.trigger")
local blink_menu = require("blink.cmp.completion.windows.menu")
local blink_list = require("blink.cmp.completion.list")
check(
  vim.wait(2000, function() return blink_trigger.buffer_events ~= nil end, 10),
  "Blink completion event pipeline should finish setup"
)
check(graphql.is_context(source, 11, 4), "Blink fixture cursor should remain in a GraphQL completion context")
local blink_provider = require("blink.cmp.sources.lib").get_provider_by_id("kulala_graphql")
check(blink_provider:enabled(), "Blink should enable the Kulala GraphQL provider at the fixture cursor")
local direct_source_response
require("plugins.kulala.completion").new():get_completions({
  bufnr = source,
  cursor = { 12, 4 },
  trigger = { kind = "keyword", initial_kind = "keyword" },
}, function(response)
  direct_source_response = response
end)
check(
  vim.wait(5000, function()
    return direct_source_response and #direct_source_response.items > 0
  end, 20),
  "Kulala GraphQL Blink source should return items before provider processing"
)
blink_trigger.hide()
blink_menu.close()
local blink_context = blink_trigger.show({
  force = true,
  providers = { "kulala_graphql" },
  trigger_kind = "keyword",
})
check(blink_context ~= nil, "Blink should create a completion context for the GraphQL fixture")
check(
  vim.wait(5000, function()
    return blink_provider.list and #blink_provider.list.items > 0
  end, 20),
  "Blink provider should receive Kulala GraphQL source items: "
    .. vim.inspect(blink_provider.list and blink_provider.list.items or nil)
)
check(
  vim.wait(5000, function()
    return vim.iter(blink_list.items):any(function(item)
      return item.source_id == "kulala_graphql" and item.label == "category"
    end)
  end, 20),
  "Blink should retain context-correct Kulala GraphQL completion items: " .. vim.inspect(blink_list.items)
)
check(blink.is_menu_visible(), "Blink should auto-show late Kulala GraphQL completion items")
blink_trigger.hide()
blink_menu.close()

vim.lsp.util.open_floating_preview = function(lines, _, options)
  preview_lines = lines
  preview_options = options
  return 0, 0
end
vim.api.nvim_set_current_buf(source)
vim.api.nvim_win_set_cursor(0, { 6, 6 })
graphql.hover()
local preview = table.concat(preview_lines or {}, "\n")
check(preview:find("category", 1, true) ~= nil, "K should identify the GraphQL field")
check(preview:find("FailureCategory!", 1, true) ~= nil, "K should show the field type")
check(
  preview:find("Failure category documentation.", 1, true) ~= nil,
  "K should show schema documentation"
)
check(not preview:find("X-Api-Key", 1, true), "K must not show resolved authentication headers")
check(preview_options and preview_options.focusable == false, "GraphQL field documentation should not steal focus")

-- A global invalidation can race an in-flight schema read. The stale child
-- must retain and requeue its own waiter without clearing the replacement
-- loading group or leaving completion unresolved.
local concurrency_system = vim.system
local pending_schema_reads = {}
vim.system = function(command, options, callback)
  if command[1] == "sqlite3" and vim.tbl_contains(command, vim.fs.joinpath(schema_fixture_dir, "kulala.db")) then
    pending_schema_reads[#pending_schema_reads + 1] = callback
    return { kill = function() end }
  end
  return concurrency_system(command, options, callback)
end
graphql.clear_cache()
local reloaded_after_clear = 0
graphql.refresh_schema(source, function(schema)
  if schema then reloaded_after_clear = reloaded_after_clear + 1 end
end)
check(#pending_schema_reads == 1, "schema reload fixture should start its first read")
graphql.clear_cache()
pending_schema_reads[1]({ code = 0, stdout = vim.json.encode(schema_fixture) })
check(
  vim.wait(1000, function() return #pending_schema_reads == 2 end),
  "a stale schema read should requeue its waiter after global invalidation"
)
check(reloaded_after_clear == 0, "stale schema data must not reach the waiting completion")
pending_schema_reads[2]({ code = 0, stdout = vim.json.encode(schema_fixture) })
check(
  vim.wait(1000, function() return reloaded_after_clear == 1 end),
  "replacement schema read should resolve the original waiter exactly once"
)
vim.system = concurrency_system

vim.lsp.get_clients = original_get_clients
vim.lsp.buf_attach_client = original_attach
vim.lsp.util.open_floating_preview = original_preview
vim.api.nvim_buf_delete(source, { force = true })
bridge.effective_data_dir = original_effective_data_dir
vim.env.URL = original_process_url
graphql.clear_cache()
vim.fn.delete(schema_fixture_dir, "rf")

if #failures > 0 then
  io.stderr:write(("Kulala GraphQL context test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala GraphQL context test passed: %d assertions"):format(assertions))
