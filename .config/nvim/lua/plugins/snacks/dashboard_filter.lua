local M = {}

local excluded_names = {
  [".DS_Store"] = true,
  [".git-credentials"] = true,
  [".netrc"] = true,
  [".npmrc"] = true,
  [".pypirc"] = true,
  COMIT_EDITMSG = true,
  COMMIT_EDITMSG = true,
  MERGE_MSG = true,
  SQUASH_MSG = true,
  TAG_EDITMSG = true,
  id_dsa = true,
  id_ecdsa = true,
  id_ed25519 = true,
  id_rsa = true,
}

local excluded_components = {
  [".git"] = true,
  [".venv"] = true,
  node_modules = true,
}

local home = vim.fs.normalize(vim.fn.expand("~"))
local excluded_home_roots = vim.tbl_map(function(path)
  return vim.fs.joinpath(home, path)
end, {
  ".aws",
  ".azure",
  ".config/gh",
  ".config/gcloud",
  ".docker",
  ".gnupg",
  ".kube",
  ".ssh",
})

local function is_within(path, root)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

---@param path string
---@return boolean
function M.excluded(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  local name = vim.fs.basename(path)

  if excluded_names[name] then return true end
  if name == ".env" or (name:match("^%.env%.") and not name:match("%.example$") and not name:match("%.sample$")) then
    return true
  end
  if name:match("%.pem$") or name:match("%.key$") then return true end

  for component in path:gmatch("[^/]+") do
    if excluded_components[component] then return true end
  end
  for _, root in ipairs(excluded_home_roots) do
    if is_within(path, root) then return true end
  end
  return false
end

---@param path string
---@return boolean
function M.allow(path)
  return not M.excluded(path)
end

return M
