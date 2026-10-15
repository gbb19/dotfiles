-- Keep environment tooling lazy; Nix/direnv remain responsible for provisioning.
for name, method in pairs({ PythonEnvSelect = "select", PythonEnvReset = "reset", PythonEnvInfo = "info" }) do
  vim.api.nvim_create_user_command(name, function() require("plugins.python.environment")[method]() end, {
    desc = "Python environment: " .. method,
  })
end
vim.keymap.set("n", "<leader>cv", function() require("plugins.python.environment").select() end, {
  desc = "Select Python Environment",
})
