local source_config = require("plugins.snacks.files")._test.source_config

local function executable(available)
  return function(command) return available[command] and 1 or 0 end
end

local function check(actual, expected, message)
  if not vim.deep_equal(actual, expected) then
    io.stderr:write(("%s: expected %s, got %s\n"):format(message, vim.inspect(expected), vim.inspect(actual)))
    vim.cmd("cquit 1")
  end
end

check(source_config(false, executable({})), {}, "non-Windows should retain Snacks auto-detection")
check(source_config(true, executable({ fd = true })), { cmd = "fd" }, "Windows should prefer fd")
check(
  source_config(true, executable({ fdfind = true })),
  { cmd = "fd" },
  "Windows should select the fd command group when only fdfind is available"
)
check(source_config(true, executable({ rg = true })), { cmd = "rg" }, "Windows should fall back to ripgrep")
check(
  source_config(true, executable({})),
  { cmd = "rg" },
  "Windows must never fall through to the incompatible system find.exe"
)

print("Snacks Windows file finder selection passed")
