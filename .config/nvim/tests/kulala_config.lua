local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_buf = vim.api.nvim_get_current_buf()
local original_selected_env = vim.g.kulala_selected_env

local http_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(http_buf)
vim.api.nvim_buf_set_name(http_buf, "/tmp/kulala_config.http")
vim.bo[http_buf].filetype = "http"

local loaded, load_error = pcall(require, "plugins.kulala")
check(loaded, "Kulala configuration failed to load: " .. tostring(load_error))

if loaded then
  local config = require("kulala.config").get()
  check(type(config.before_request) == "function", "Kulala requests should start Fidget progress")
  check(config.kulala_core.timeout == 0, "Kulala requests should not have a subprocess timeout")
  check(config.debug == 2, "Kulala routine info logs should not remain in the command line")
  check(config.default_env == "local", "Kulala default environment should be local")
  check(config.environment_scope == "b", "Kulala environment selection should be buffer-local")
  check(
    type(config.global_keymaps) == "table" and next(config.global_keymaps) == nil,
    "Kulala upstream global keymaps should stay disabled"
  )
  check(config.session.restore == false, "Kulala UI session restoration should stay disabled")
  check(config.ui.win_opts.wo.foldenable == false, "Kulala response windows should open with folds disabled")
  check(config.lsp.enable == true, "Kulala built-in LSP should be enabled")
  check(vim.tbl_contains(config.lsp.filetypes, "http"), "Kulala LSP should attach to http buffers")
  check(vim.tbl_contains(config.lsp.filetypes, "rest"), "Kulala LSP should attach to rest buffers")
  check(not vim.tbl_contains(config.lsp.filetypes, "graphql"), "Project GraphQL LSP should own graphql buffers")
  check(
    config.lsp.enforce_external_script_naming_convention == true,
    "Kulala LSP must not attach to ordinary JavaScript/TypeScript/Lua files"
  )
  local bridge = require("kulala.cmd.kulala_core_bridge")
  check(
    bridge._nvim_config_completion_buffer_guard == true,
    "Kulala completion should guard late callbacks for deleted buffers"
  )
  local cancelled_completion_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_delete(cancelled_completion_buf, { force = true })
  check(
    pcall(bridge.apply_completion_text_edits, {
      { label = "GRAPHQL", insertText = "GRAPHQL" },
    }, cancelled_completion_buf, { line = 0, character = 0 }),
    "a cancelled Kulala completion must not read its deleted synthetic buffer"
  )

  local expected_maps = {
    [" kr"] = "Kulala: Run Current Request",
    [" ka"] = "Kulala: Run All Requests",
    [" kl"] = "Kulala: Replay Last Request",
    [" kf"] = "Kulala: Find Named Request",
    [" ke"] = "Kulala: Select Environment",
    [" k?"] = "Kulala: GraphQL Health",
    [" kg"] = "Kulala: Download GraphQL Schema (Environment)",
    [" ks"] = "Kulala: Search GraphQL Schema",
    [" ki"] = "Kulala: Inspect Resolved Request",
    [" ko"] = "Kulala: Open Latest Result",
    [" kh"] = "Kulala: Result History",
    [" kx"] = "Kulala: Clear Buffer Results",
    [" kd"] = "Kulala: Run and Save Example",
    [" kv"] = "Kulala: View Examples",
    [" kc"] = "Kulala: Copy Request as cURL",
    [" kn"] = "Kulala: Next Request",
    [" kp"] = "Kulala: Previous Request",
  }
  local maps = {}
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(http_buf, "n")) do
    maps[map.lhs] = map.desc
  end
  for lhs, desc in pairs(expected_maps) do
    check(maps[lhs] == desc, ("Kulala mapping changed: %s"):format(lhs))
  end
  local insert_maps = vim.api.nvim_buf_get_keymap(http_buf, "i")
  check(
    vim.iter(insert_maps):any(
      function(map)
        return (map.lhs == "<C-Space>" or map.lhs == "<C-@>")
          and map.desc == "Kulala: Show Completion"
          and type(map.callback) == "function"
      end
    ),
    "HTTP buffers should expose a terminal-safe manual Kulala completion mapping"
  )

  local root = vim.fn.tempname()
  local service_dir = vim.fs.joinpath(root, "services", "identity")
  vim.fn.mkdir(service_dir, "p")
  vim.fn.writefile({}, vim.fs.joinpath(root, ".gitignore"))
  vim.fn.writefile({
    vim.json.encode({
      dev = {
        API_URL = "https://root.example.test",
        ROOT_PUBLIC = "root-public",
      },
    }),
  }, vim.fs.joinpath(root, "http-client.env.json"))
  vim.fn.writefile({
    vim.json.encode({
      dev = {
        API_TOKEN = "root-token",
        ROOT_PRIVATE = "root-private",
      },
    }),
  }, vim.fs.joinpath(root, "http-client.private.env.json"))
  vim.fn.writefile({
    vim.json.encode({
      dev = {
        API_URL = "https://identity.example.test",
      },
    }),
  }, vim.fs.joinpath(service_dir, "http-client.env.json"))
  vim.fn.writefile({
    vim.json.encode({
      dev = {
        API_TOKEN = "identity-token",
      },
    }),
  }, vim.fs.joinpath(service_dir, "http-client.private.env.json"))

  local request_path = vim.fs.joinpath(service_dir, "users.http")
  vim.fn.writefile({ "GET {{API_URL}}/users" }, request_path)
  local env_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(env_buf, request_path)
  vim.api.nvim_set_current_buf(env_buf)
  vim.g.kulala_selected_env = "dev"

  local env = require("kulala.parser.env").get_env()
  check(env.API_URL == "https://identity.example.test", "nearest public env should override root")
  check(env.API_TOKEN == "identity-token", "nearest private env should override root")
  check(env.ROOT_PUBLIC == "root-public", "subdirectory should inherit root public env")
  check(env.ROOT_PRIVATE == "root-private", "subdirectory should inherit root private env")

  vim.api.nvim_set_current_buf(http_buf)
  vim.api.nvim_buf_delete(env_buf, { force = true })
  vim.fn.delete(root, "rf")
end

vim.g.kulala_selected_env = original_selected_env
vim.api.nvim_set_current_buf(original_buf)
vim.api.nvim_buf_delete(http_buf, { force = true })

if #failures > 0 then
  io.stderr:write(
    ("Kulala configuration failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Kulala configuration passed: %d assertions"):format(assertions))
