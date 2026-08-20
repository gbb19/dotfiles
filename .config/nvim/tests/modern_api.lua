-- Source-level guardrails for the Neovim 0.12 API surface.
-- Loading every module is intentionally avoided here: several modules are
-- optional/plugin-backed, while these deprecated spellings are source facts.

local config_root = vim.fs.normalize(vim.fn.stdpath("config"))
local files = { vim.fs.joinpath(config_root, "init.lua") }
for _, directory in ipairs({ "lua", "ftplugin", "tests" }) do
  vim.list_extend(files, vim.fn.glob(vim.fs.joinpath(config_root, directory, "**", "*.lua"), false, true))
end
table.sort(files)

local function relative(path) return vim.fs.normalize(path):sub(#config_root + 2):gsub("\\", "/") end

-- Keep these strings assembled so this regression test does not match its own
-- source when it scans the rest of the repository.
local legacy_api = {
  { needle = "vim" .. ".diff", replacement = "vim.text.diff" },
  { needle = "vim" .. ".highlight", replacement = "vim.hl" },
  { needle = "nvim_buf_add_" .. "highlight", replacement = "vim.hl.range or extmarks" },
  { needle = "vim.fn." .. "termopen", replacement = "vim.fn.jobstart(..., { term = true, ... })" },
  { needle = "vim" .. ".loop", replacement = "vim.uv" },
}

local known_provider_path = "lua/plugins/lsp/completion.lua"

local function is_known_blink_provider(lines, line_number, line)
  if line ~= "        buffer = {" then return false end
  local trim = vim.trim
  local enabled = trim(lines[line_number + 1] or "")
  local next_line = trim(lines[line_number + 2] or "")
  local after_next = trim(lines[line_number + 3] or "")
  local formatted_callback = enabled
      == 'enabled = function() return not require("plugins.kulala.graphql").is_context() end,'
    and next_line == "opts = {"
    and after_next == "get_bufnrs = M.buffer_completion_bufnrs,"
  local expanded_callback = enabled == "enabled = function()"
    and next_line:find("plugins.kulala.graphql", 1, true) ~= nil
    and trim(lines[line_number + 3] or "") == "end,"
    and trim(lines[line_number + 4] or "") == "opts = {"
    and trim(lines[line_number + 5] or "") == "get_bufnrs = M.buffer_completion_bufnrs,"
  return formatted_callback or expanded_callback
end

local failures = {}
local scanned = 0
local provider_seen = false

for _, path in ipairs(files) do
  local relpath = relative(path)
  -- The scanner itself documents each forbidden spelling above; excluding
  -- exactly this file avoids a self-match without weakening the scan.
  if relpath ~= "tests/modern_api.lua" then
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    local lines = vim.split(source, "\n", { plain = true })
    scanned = scanned + 1

    for _, rule in ipairs(legacy_api) do
      if source:find(rule.needle, 1, true) then
        failures[#failures + 1] = ("%s contains legacy API; use %s"):format(relpath, rule.replacement)
      end
    end

    for line_number, line in ipairs(lines) do
      local buffer_key = line:match("^%s*buffer%s*=") or line:match("[,{}]%s*buffer%s*=")
      if buffer_key then
        if relpath == known_provider_path and is_known_blink_provider(lines, line_number, line) then
          provider_seen = true
        else
          failures[#failures + 1] = ("%s:%d uses deprecated buffer =; use buf = for Neovim API option tables"):format(
            relpath,
            line_number
          )
        end
      end
    end
  end
end

if not provider_seen then
  failures[#failures + 1] = "Blink buffer provider schema was not found at its narrow semantic-field allowlist"
end

if #failures > 0 then error("Neovim modern API source scan failed:\n- " .. table.concat(failures, "\n- ")) end

print(("Neovim modern API source scan passed: %d files"):format(scanned))
