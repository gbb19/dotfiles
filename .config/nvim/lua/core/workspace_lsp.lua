-- LSP lifecycle cleanup for workspace roots that no longer own a native tab.

local M = {}

local function normalize(path)
  if type(path) ~= "string" or path == "" then return nil end
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function path_within(path, root)
  path, root = normalize(path), normalize(root)
  if not path or not root then return false end
  local relative = vim.fs.relpath(root, path)
  return relative ~= nil
    and relative ~= ".."
    and not relative:match("^%.%.[/\\]")
end

local function folder_path(folder)
  if type(folder) ~= "table" or type(folder.uri) ~= "string" then return nil end
  local ok, path = pcall(vim.uri_to_fname, folder.uri)
  return ok and path or nil
end

local function belongs_to_root(client, root)
  -- A rootless client may be intentionally shared process-wide. Only reclaim
  -- clients whose concrete root is contained by the closed workspace.
  if not path_within(client.root_dir, root) then return false end

  -- Be conservative with multi-folder servers: if any advertised workspace is
  -- outside the closed root, another workspace may still own this client.
  for _, folder in ipairs(client.workspace_folders or {}) do
    local path = folder_path(folder)
    if not path or not path_within(path, root) then return false end
  end
  return true
end

local function is_stopped(client)
  if type(client.is_stopped) ~= "function" then return false end
  local ok, stopped = pcall(client.is_stopped, client)
  return ok and stopped == true
end

---@param root string
---@param opts? { root_active?: fun(root: string): boolean, clients?: vim.lsp.Client[] }
---@return integer stopped
function M.stop_orphaned(root, opts)
  root = normalize(root)
  if not root then return 0 end
  if opts and opts.root_active and opts.root_active(root) then return 0 end

  local clients = opts and opts.clients or vim.lsp.get_clients()
  local stopped = 0
  for _, client in ipairs(clients) do
    if belongs_to_root(client, root)
      and next(client.attached_buffers or {}) == nil
      and not is_stopped(client)
      and type(client.stop) == "function"
    then
      local ok = pcall(client.stop, client, client.exit_timeout)
      if ok then stopped = stopped + 1 end
    end
  end
  return stopped
end

---Stop every LSP client during final Neovim teardown.
---
---Workspace-tab cleanup intentionally keeps clients that may still be shared
---by another tab. Process exit has no remaining workspace owner, so all
---clients must be asked to shut down. Give well-behaved servers a short
---grace period first, then force-stop anything that did not exit; this also
---prevents wrapper servers such as vtsls from leaving child tsserver jobs.
---@param opts? { clients?: vim.lsp.Client[], grace_period_ms?: integer }
---@return integer stopped
function M.stop_all(opts)
  local clients = opts and opts.clients or vim.lsp.get_clients()
  local grace_period = opts and opts.grace_period_ms or 500
  local active = {}
  local stopped = 0

  for _, client in ipairs(clients) do
    if not is_stopped(client) and type(client.stop) == "function" then
      active[#active + 1] = client
      local ok = pcall(client.stop, client, false)
      if ok then stopped = stopped + 1 end
    end
  end

  if #active > 0 and grace_period > 0 then
    vim.wait(grace_period, function()
      return vim.iter(active):all(is_stopped)
    end, 10)
  end

  for _, client in ipairs(active) do
    if not is_stopped(client) then pcall(client.stop, client, true) end
  end
  return stopped
end

return M
