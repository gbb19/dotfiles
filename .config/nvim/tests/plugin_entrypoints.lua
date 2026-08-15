local modules = {
  "plugins.snacks",
  "plugins.snacks.files",
  "plugins.snacks.grep",
  "plugins.snacks.git",
  "plugins.snacks.git_log",
  "plugins.snacks.git_help",
  "plugins.snacks.dashboard_git",
  "plugins.snacks.worktrees",
  "plugins.snacks.terminal",
  "plugins.dap.integrations",
  "plugins.dap.node",
  "plugins.dap.ui",
  "plugins.dap.virtual_text",
  "plugins.overseer.workspace",
  "plugins.bufferline.navigation",
  "plugins.bufferline.pins",
  "plugins.bufferline.workspace_tabs",
  "plugins.database.statusline",
  "plugins.lualine.worktree",
  "plugins.snacks.buffers",
  "plugins.snacks.keymaps",
  "plugins.snacks.layout",
  "plugins.lsp",
  "plugins.lsp.path",
  "plugins.lsp.picker",
  "plugins.lsp.completion",
  "plugins.lsp.mason",
  "plugins.lsp.diagnostics",
  "plugins.kulala.loader",
  "plugins.kulala.buffers",
  "plugins.kulala.completion",
  "plugins.kulala.examples",
  "plugins.kulala.graphql",
  "plugins.kulala.inspect",
  "plugins.kulala.progress",
  "plugins.kulala.results",
  "plugins.kulala.schema",
  "plugins.kulala.statusline",
  "plugins.diffview.actions",
  "plugins.diffview.progress",
  "plugins.diffview.review",
  "core.commands",
  "core.autocmds",
  "core.external",
  "core.files",
  "core.notify",
  "core.project_config",
  "core.git.feature",
  "core.git.worktrees",
  "core.workspace_tabs",
  "core.workspace_lsp",
  "core.workspace_session",
}

local failures = {}
for _, module in ipairs(modules) do
  local ok, err = pcall(require, module)
  if not ok then failures[#failures + 1] = module .. ": " .. tostring(err) end
end

if #failures > 0 then
  io.stderr:write("Plugin entrypoint smoke test failed:\n- " .. table.concat(failures, "\n- ") .. "\n")
  vim.cmd("cquit 1")
end

print(("Plugin entrypoint smoke test passed: %d modules"):format(#modules))
