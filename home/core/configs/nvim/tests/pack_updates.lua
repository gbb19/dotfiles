-- Native updates through a Home Manager-style symlink to a writable checkout.
local fixture = vim.fn.tempname()
local source = vim.fs.joinpath(fixture, "plugin")
local checkout = vim.fs.joinpath(fixture, "checkout")
local config = vim.fs.joinpath(fixture, "config")
local store = vim.fs.joinpath(fixture, "store")
for _, path in ipairs({ source, checkout, config, store }) do
  vim.fn.mkdir(path, "p")
end
assert(vim.uv.fs_symlink(checkout, vim.fs.joinpath(store, "nvim")))
assert(vim.uv.fs_symlink(vim.fs.joinpath(store, "nvim"), vim.fs.joinpath(config, "nvim")))
assert(vim.uv.fs_chmod(store, 365)) -- 0555: the store parent is read-only.

local script = vim.fs.joinpath(fixture, "verify.lua")
vim.fn.writefile(vim.split([=[
local fixture = assert(vim.env.PACK_UPDATE_FIXTURE)
local source = vim.fs.joinpath(fixture, "plugin")
local function git(args)
  local argv = { "git", "-C", source }
  vim.list_extend(argv, args)
  local result = vim.system(argv, { text = true }):wait(10000)
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end
git({ "init", "-b", "main" })
git({ "config", "user.name", "Package Test" })
git({ "config", "user.email", "package-test@example.invalid" })
git({ "config", "commit.gpgsign", "false" })
local function commit(version)
  vim.fn.writefile({ version }, vim.fs.joinpath(source, "version.txt"))
  git({ "add", "version.txt" })
  git({ "commit", "-m", version })
  return git({ "rev-parse", "HEAD" })
end
local initial = commit("initial")
require("core.commands.pack")
vim.pack.add({ { src = source, name = "fixture-plugin" } }, { confirm = false, load = false })
local function revision()
  local path = vim.fs.joinpath(vim.fn.stdpath("config"), "nvim-pack-lock.json")
  return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).plugins["fixture-plugin"].rev
end
assert(revision() == initial, "install writes the checkout lockfile")
local updated = commit("confirmed")
vim.cmd.PackageUpdate()
assert(vim.bo.buftype == "acwrite", "regular update opens the native confirmation report")
assert(revision() == initial, "regular update waits for confirmation")
vim.cmd.write()
assert(revision() == updated, "confirmation writes the new revision through the symlink")
vim.cmd.bwipeout()
local forced = commit("forced")
vim.cmd.PackageUpdateForce()
assert(revision() == forced, "force update writes without confirmation")
local direct = vim.json.decode(table.concat(vim.fn.readfile(vim.fs.joinpath(fixture, "checkout", "nvim-pack-lock.json")), "\n"))
assert(direct.plugins["fixture-plugin"].rev == forced, "lockfile is stored in the writable checkout")
print("Native package update test passed: install, confirmation, force, writable lockfile")
vim.cmd.qa()
]=], "\n"), script)

local result = vim.system({
  vim.v.progpath,
  "--headless",
  "-u", "NONE",
  "-n",
  "-i", "NONE",
  "--cmd", "set rtp^=" .. vim.fn.fnameescape(vim.fn.getcwd()),
  "-l", script,
}, {
  text = true,
  env = {
    PACK_UPDATE_FIXTURE = fixture,
    XDG_CONFIG_HOME = config,
    XDG_DATA_HOME = vim.fs.joinpath(fixture, "data"),
    XDG_STATE_HOME = vim.fs.joinpath(fixture, "state"),
    XDG_CACHE_HOME = vim.fs.joinpath(fixture, "cache"),
    NVIM_LOG_FILE = vim.fs.joinpath(fixture, "nvim.log"),
    GIT_CONFIG_NOSYSTEM = "1",
    GIT_CONFIG_GLOBAL = "/dev/null",
  },
}):wait(20000)
assert(vim.uv.fs_chmod(store, 493)) -- Restore 0755 for fixture cleanup.
vim.fn.delete(fixture, "rf")
assert(result.code == 0 and not result.stderr:find("Error"), result.stderr .. result.stdout)
print("Package update regression passed")
