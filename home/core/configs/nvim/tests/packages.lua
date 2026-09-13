local packages = require("core.packages")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local specs = packages.specs()
local names = packages.declared_names()
local owners = packages.owners()
local groups = packages.group_names()
check(#specs == 30, ("package registry should declare 30 plugins, got %d"):format(#specs))
check(#names == 30, ("package registry should expose 30 names, got %d"):format(#names))
check(#groups == 20, ("package registry should expose 20 loading groups, got %d"):format(#groups))

local seen_groups = {}
for _, group in ipairs(groups) do
  check(seen_groups[group] == nil, "plugin group should occur only once: " .. group)
  seen_groups[group] = true
end

local sorted_names = vim.deepcopy(names)
table.sort(sorted_names)
check(vim.deep_equal(names, sorted_names), "declared plugin names should be deterministic and sorted")

local seen = {}
for index, spec in ipairs(specs) do
  check(spec.name == names[index], "declared names and specs should use the same deterministic order")
  check(seen[spec.name] == nil, "plugin should have only one registry owner: " .. spec.name)
  seen[spec.name] = spec.group
  check(owners[spec.name] == spec.group, "registry owner mismatch: " .. spec.name)
end

local unknown_ok = pcall(packages.add, "__unknown_package_group__")
check(not unknown_ok, "registry should reject unknown plugin groups")

local native_add = vim.pack.add
local received, received_opts
vim.pack.add = function(entries, opts)
  received, received_opts = entries, opts
end
packages.add("theme", { load = false })
vim.pack.add = native_add
check(received[3].name == "catppuccin", "native spec must preserve Catppuccin alias")
check(received[3].src == "https://github.com/catppuccin/nvim", "alias must retain source")
check(received_opts.load == false, "registry should forward native add options")

local lock_path = vim.fs.joinpath(vim.fn.stdpath("config"), "nvim-pack-lock.json")
local lock_file = assert(io.open(lock_path, "r"), "could not open nvim-pack-lock.json")
local lock = vim.json.decode(lock_file:read("*a"))
lock_file:close()

local locked_names = vim.tbl_keys(lock.plugins)
table.sort(locked_names)
check(#locked_names == 30, ("lockfile should contain 30 plugins, got %d"):format(#locked_names))
check(vim.deep_equal(names, locked_names), "registry names should match every lockfile plugin name")

for _, spec in ipairs(specs) do
  local locked = lock.plugins[spec.name]
  check(locked ~= nil, "registry plugin is missing from lockfile: " .. spec.name)
  if locked then check(spec.src == locked.src, "registry source differs from lockfile: " .. spec.name) end

  if spec.name == "blink.cmp" then
    check(spec.version == vim.version.range("1"), "blink.cmp should keep the version 1 range")
    check(tostring(spec.version) == locked.version, "blink.cmp range should match the lockfile")
    check(spec.version:has(vim.version.parse("1.5.0")), "blink.cmp version 1 range should include 1.x")
    check(not spec.version:has(vim.version.parse("2.0.0")), "blink.cmp version 1 range should exclude 2.x")
  elseif spec.name == "kulala.nvim" then
    check(spec.version == vim.version.range("6"), "Kulala should keep the version 6 range")
    check(tostring(spec.version) == locked.version, "Kulala range should match the lockfile")
    check(spec.version:has(vim.version.parse("6.5.0")), "Kulala version 6 range should include 6.x")
    check(not spec.version:has(vim.version.parse("7.0.0")), "Kulala version 6 range should exclude 7.x")
  else
    check(spec.version == nil, "unversioned plugin should not gain a registry version range: " .. spec.name)
  end
end

local installed = {
  { spec = { name = "z-unused" } },
  { spec = { name = "snacks.nvim" } },
  { spec = { name = "a-unused" } },
  { spec = { name = "z-unused" } },
}
local expected_candidates = { "a-unused", "z-unused" }
check(
  vim.deep_equal(packages.clean_candidates(installed), expected_candidates),
  "PackClean candidates should be sorted, deduplicated, and exclude declared plugins"
)
local reversed = {}
for index = #installed, 1, -1 do
  reversed[#reversed + 1] = installed[index]
end
check(
  vim.deep_equal(packages.clean_candidates(reversed), expected_candidates),
  "PackClean candidate computation should not depend on installed order"
)

if #failures > 0 then
  io.stderr:write("Package registry test failed:\n- " .. table.concat(failures, "\n- ") .. "\n")
  vim.cmd("cquit 1")
end

print(("Package registry test passed: %d assertions"):format(assertions))
