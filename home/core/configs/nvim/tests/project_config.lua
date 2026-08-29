local project_config = require("core.project_config")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function keymap(buf, lhs)
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
    if map.lhs == lhs then return map end
  end
end

check(vim.fn.exists(":ProjectConfigReview") == 2, "manual project config review command should be registered")
check(not vim.o.exrc, "native exrc loader must stay disabled to avoid a second unreviewed prompt path")

local temp_root = vim.fn.tempname()
local project_root = vim.fs.joinpath(temp_root, "project")
local child = vim.fs.joinpath(project_root, "src")
local config_path = vim.fs.joinpath(project_root, ".nvim.lua")
local database = vim.fs.joinpath(temp_root, "trust")
local original_state_home = vim.env.XDG_STATE_HOME
vim.fn.mkdir(child, "p")
vim.fn.writefile({ "vim.g.ProjectConfigTest = 'loaded'" }, config_path)
local fullpath = vim.uv.fs_realpath(config_path)

local ok, err = xpcall(function()
  local status, contents, classified_path, hash = project_config.classify(config_path, database)
  check(status == "unknown", "new project config should require a trust decision")
  check(contents and contents:find("ProjectConfigTest", 1, true), "classification should preserve file contents")
  check(classified_path == fullpath and hash ~= nil, "classification should resolve the path and content hash")
  vim.g.ProjectConfigTest = nil
  local pending = project_config.load_trusted(child, { database = database })
  check(#pending == 1, "unknown project config should be queued for review")
  check(vim.g.ProjectConfigTest == nil, "unknown project config must not execute before trust")

  vim.fn.writefile({ hash .. " " .. fullpath }, database)
  status = project_config.classify(config_path, database)
  check(status == "allowed", "matching trusted content should be allowed")
  vim.g.ProjectConfigTest = nil
  pending = project_config.load_trusted(child, { database = database })
  check(#pending == 0 and vim.g.ProjectConfigTest == "loaded", "trusted config should load before the main UI")

  vim.fn.writefile({ "! " .. fullpath }, database)
  status = project_config.classify(config_path, database)
  check(status == "denied", "denied project config should remain denied")
  vim.g.ProjectConfigTest = nil
  project_config.load_trusted(child, { database = database })
  check(vim.g.ProjectConfigTest == nil, "denied project config must never execute")

  vim.fn.writefile({ "vim.g.ProjectConfigTest = 'changed'" }, config_path)
  vim.fn.writefile({ hash .. " " .. fullpath }, database)
  status = project_config.classify(config_path, database)
  check(status == "unknown", "changed trusted content should require another review")
  project_config.load_trusted(child, { database = database })
  check(vim.g.ProjectConfigTest == nil, "changed trusted content must not execute with a stale hash")
  check(
    vim.iter(project_config.discover(child)):any(function(path) return vim.uv.fs_realpath(path) == fullpath end),
    "project config discovery should search parent directories"
  )
  check(
    vim.tbl_contains(project_config.scan_pending(child, database), fullpath),
    "pending scan should find changed config without executing it"
  )

  local review_events = 0
  local review_group = vim.api.nvim_create_augroup("ProjectConfigSecurityTest", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPre", "BufReadPost", "FileType" }, {
    group = review_group,
    callback = function(args)
      if vim.api.nvim_buf_get_name(args.buf) == fullpath then review_events = review_events + 1 end
    end,
  })
  local trusted_opts = nil
  local restarted = false
  local win, buf = project_config.review(config_path, {
    trust = function(opts)
      trusted_opts = opts
      return true, fullpath
    end,
    restart = function() restarted = true end,
    notify = function() end,
  })
  check(win and vim.api.nvim_win_get_config(win).relative == "editor", "trust review should open in a floating window")
  check(not vim.bo[buf].modifiable and not vim.bo[buf].buflisted, "trust review should be read-only and unlisted")
  check(vim.bo[buf].buftype == "nofile", "untrusted content should be isolated in a scratch buffer")
  check(not vim.bo[buf].modeline and not vim.bo[buf].swapfile, "untrusted preview should disable modelines and swap")
  check(review_events == 0, "untrusted preview must not trigger file-read or filetype autocommands")
  local trust_map = keymap(buf, "t")
  check(trust_map and trust_map.desc == "Trust and Restart", "trust popup should expose an explicit trust action")
  trust_map.callback()
  check(
    vim.wait(1000, function() return restarted end, 10),
    "trusting reviewed content should restart for deterministic startup loading"
  )
  check(
    trusted_opts and trusted_opts.action == "allow" and trusted_opts.bufnr == buf,
    "trust action should hash the exact reviewed buffer"
  )
  check(not vim.api.nvim_win_is_valid(win), "trust popup should close after a decision")

  local denied_opts = nil
  win, buf = project_config.review(config_path, {
    trust = function(opts)
      denied_opts = opts
      return true, fullpath
    end,
    notify = function() end,
  })
  local deny_map = keymap(buf, "d")
  check(deny_map and deny_map.desc == "Deny Project Config", "trust popup should expose a persistent deny action")
  deny_map.callback()
  check(denied_opts and denied_opts.action == "deny", "deny action should persist through vim.secure.trust")
  check(not vim.api.nvim_win_is_valid(win), "deny should close the trust popup")

  local race_trust_called = false
  win, buf = project_config.review(config_path, {
    trust = function()
      race_trust_called = true
      return true, fullpath
    end,
    notify = function() end,
  })
  vim.fn.writefile({ "vim.g.ProjectConfigTest = 'changed-again'" }, config_path)
  keymap(buf, "t").callback()
  check(not race_trust_called, "trust must stop when the file changes after review")
  check(vim.api.nvim_win_is_valid(win), "changed-file warning should keep the review visible")
  keymap(buf, "q").callback()

  local isolated_state = vim.fs.joinpath(temp_root, "state")
  vim.fn.mkdir(vim.fs.joinpath(isolated_state, "nvim"), "p")
  vim.env.XDG_STATE_HOME = isolated_state
  local native_restart = false
  win, buf = project_config.review(config_path, {
    restart = function() native_restart = true end,
    notify = function() end,
  })
  keymap(buf, "t").callback()
  check(
    vim.wait(1000, function() return native_restart end, 10),
    "native trust API should accept reviewed scratch bytes"
  )
  check(project_config.classify(config_path) == "allowed", "native trust database should match reviewed content")

  win, buf = project_config.review(config_path, { notify = function() end })
  keymap(buf, "d").callback()
  check(project_config.classify(config_path) == "denied", "native deny action should persist in the standard database")
  vim.api.nvim_del_augroup_by_id(review_group)
end, debug.traceback)

vim.env.XDG_STATE_HOME = original_state_home
vim.fn.delete(temp_root, "rf")
vim.g.ProjectConfigTest = nil
if not ok then error(err) end

print(("Project config trust test passed: %d assertions"):format(assertions))
