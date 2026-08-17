local compat = require("plugins.snacks.dashboard_compat")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local original_create_augroup = vim.api.nvim_create_augroup
local group_ids = {}
local fake_snacks = {
  dashboard = {
    open = function()
      group_ids[#group_ids + 1] = vim.api.nvim_create_augroup("snacks_dashboard", { clear = true })
      return group_ids[#group_ids]
    end,
  },
}

check(compat.install(fake_snacks, { force = true }), "the compatibility wrapper should apply to an unpatched dashboard")
check(
  vim.api.nvim_create_augroup == original_create_augroup,
  "installing the compatibility wrapper must not replace the API globally"
)

fake_snacks.dashboard.open()
check(
  #vim.api.nvim_get_autocmds({ group = "snacks_dashboard_1" }) == 0,
  "the wrapper should assign each dashboard instance a unique augroup"
)
fake_snacks.dashboard.open()
local deleted_first = pcall(vim.api.nvim_del_augroup_by_id, group_ids[1])
local deleted_second = pcall(vim.api.nvim_del_augroup_by_id, group_ids[2])
check(deleted_first and deleted_second, "two dashboard instances must be independently deletable")
check(
  vim.api.nvim_create_augroup == original_create_augroup,
  "the API must be restored immediately after dashboard creation"
)
check(fake_snacks.dashboard._workspace_unique_augroup == true, "the wrapper should be marked as installed")

print(("Snacks dashboard compatibility test passed: %d assertions"):format(assertions))
