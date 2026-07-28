-- Single-use handoff for session-only trust across native :restart.

local M = {}

local token_env = "NVIM_WORKSPACE_TRUST_TOKEN"
local max_age_seconds = 60

local function token_directory()
  return vim.fs.joinpath(vim.fn.stdpath("run"), "workspace-security")
end

local function token_path(token)
  return vim.fs.joinpath(token_directory(), "trust-" .. token .. ".json")
end

local function random_token()
  local ok, bytes = pcall(vim.uv.random, 32)
  if not ok or type(bytes) ~= "string" or #bytes ~= 32 then return nil end
  return (bytes:gsub(".", function(byte) return ("%02x"):format(byte:byte()) end))
end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  return contents
end

---Issue a single-use grant and expose only its random nonce to the restart.
---@param root string
---@return string|nil token
---@return string|nil error
function M.issue(root)
  local directory = token_directory()
  if vim.fn.mkdir(directory, "p") == 0 and vim.fn.isdirectory(directory) ~= 1 then
    return nil, "could not create the workspace runtime directory"
  end
  pcall(vim.uv.fs_chmod, directory, 448) -- 0700

  local token = random_token()
  if not token then return nil, "could not generate a session trust token" end
  local path = token_path(token)
  local wrote, result = pcall(vim.fn.writefile, {
    vim.json.encode({
      version = 1,
      root = root,
      created = os.time(),
    }),
  }, path, "b")
  if not wrote or result ~= 0 then return nil, "could not create a session trust grant" end
  pcall(vim.uv.fs_chmod, path, 384) -- 0600
  vim.env[token_env] = token
  return token, nil
end

---Atomically consume the grant inherited by a restarted Neovim process.
---The environment value is removed before any project tooling can spawn.
---@param root string
---@return boolean
function M.consume(root)
  local token = vim.env[token_env]
  vim.env[token_env] = nil
  if type(token) ~= "string" or not token:match("^[a-f0-9]+$") or #token ~= 64 then
    return false
  end

  local source = token_path(token)
  local claimed = source .. ".claimed." .. vim.fn.getpid()
  if not vim.uv.fs_rename(source, claimed) then return false end

  local contents = read_file(claimed)
  pcall(vim.uv.fs_unlink, claimed)
  if not contents then return false end

  local ok, grant = pcall(vim.json.decode, contents)
  if not ok or type(grant) ~= "table" then return false end
  if grant.version ~= 1 or grant.root ~= root or type(grant.created) ~= "number" then return false end
  return math.abs(os.time() - grant.created) <= max_age_seconds
end

---Revoke a grant if :restart could not be started.
---@param token string|nil
function M.revoke(token)
  vim.env[token_env] = nil
  if token then pcall(vim.uv.fs_unlink, token_path(token)) end
end

return M
