-- Small URI parser for database CLI adapters.

local M = {}

function M.decode(value)
  if type(value) ~= "string" then return value end
  return (value:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

---@param raw string
---@return table|nil
function M.parse(raw)
  if type(raw) ~= "string" then return nil end
  local scheme, rest = raw:match("^([%w+.-]+)://(.*)$")
  if not scheme then return nil end

  local authority, tail = rest:match("^([^/?]*)(.*)$")
  authority = authority or ""
  tail = tail or ""

  local raw_userinfo, host_port = authority:match("^(.*)@(.*)$")
  host_port = host_port or authority
  local raw_user, raw_password
  if raw_userinfo then
    raw_user, raw_password = raw_userinfo:match("^([^:]*):(.*)$")
    raw_user = raw_user or raw_userinfo
  end

  local host, port
  if host_port:sub(1, 1) == "[" then
    host, port = host_port:match("^%[([^]]+)%]:?(%d*)$")
  else
    host, port = host_port:match("^(.-):(%d+)$")
    host = host or host_port
  end

  local path, raw_query = tail:match("^([^?]*)%??(.*)$")
  local query = {}
  for pair in (raw_query or ""):gmatch("[^&]+") do
    local key, value = pair:match("^([^=]+)=?(.*)$")
    if key then query[M.decode(key)] = M.decode(value) end
  end

  return {
    raw = raw,
    scheme = scheme:lower(),
    authority = authority,
    host = M.decode(host or ""),
    port = port ~= "" and port or nil,
    user = M.decode(raw_user),
    password = M.decode(raw_password),
    path = M.decode((path or ""):gsub("^/", "")),
    query = query,
    raw_user = raw_user,
    raw_password = raw_password,
    host_port = host_port,
  }
end

---Return whether a URI contains an inline password in either authority or
---query form. Query keys are a security boundary and are therefore matched
---case-insensitively after percent decoding; duplicate keys are intentional
---and any password key is treated as a secret.
---@param raw string
---@return boolean
function M.has_inline_password(raw)
  if type(raw) ~= "string" then return false end
  local parsed = M.parse(raw)
  if not parsed then return false end
  if parsed.raw_password ~= nil then return true end

  local rest = raw:match("^[%w+.-]+://(.*)$") or ""
  local _, suffix = rest:match("^([^/?]*)(.*)$")
  -- Split at the first query marker while retaining empty values.
  local raw_query = suffix and suffix:match("^.-(%?.*)$") or nil
  if not raw_query then return false end
  for pair in raw_query:sub(2):gmatch("[^&]*") do
    if pair ~= "" then
      local key = pair:match("^([^=]*)")
      if key and M.decode(key):lower() == "password" then return true end
    end
  end
  return false
end

---@param raw string
---@return string sanitized
---@return string|nil password
function M.without_password(raw)
  local parsed = M.parse(raw)
  if not parsed then return raw, nil end
  local password = parsed.password
  local userinfo = parsed.raw_user and (parsed.raw_user .. "@") or ""
  local rest = raw:match("^[%w+.-]+://(.*)$") or ""
  local _, suffix = rest:match("^([^/?]*)(.*)$")
  suffix = suffix or ""
  local path, raw_query = suffix:match("^([^?]*)(.*)$")
  local kept = {}
  for pair in (raw_query or ""):gmatch("[?&]([^&#]+)") do
    local raw_key, raw_value = pair:match("^([^=]+)=?(.*)$")
    if M.decode(raw_key):lower() == "password" then
      password = M.decode(raw_value)
    else
      kept[#kept + 1] = pair
    end
  end
  local query = #kept > 0 and ("?" .. table.concat(kept, "&")) or ""
  return ("%s://%s%s%s%s"):format(parsed.scheme, userinfo, parsed.host_port, path or "", query), password
end

---@param text string
---@param raw_uri? string
---@return string
function M.redact(text, raw_uri)
  text = tostring(text or "")
  text = text:gsub("(://[^:/@%s]+):[^@%s]*@", "%1:***@")
  text = text:gsub("([?&][Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]=)[^&#%s]*", "%1***")
  local parsed = raw_uri and M.parse(raw_uri) or nil
  local password
  if raw_uri then password = select(2, M.without_password(raw_uri)) end
  if password and password ~= "" then
    text = text:gsub(vim.pesc(password), "***")
  end
  if parsed and parsed.raw_password and parsed.raw_password ~= "" then
    text = text:gsub(vim.pesc(parsed.raw_password), "***")
  end
  return text
end

---@param raw string
---@return string|nil
function M.sqlite_path(raw)
  if type(raw) ~= "string" then return nil end
  local path = raw:match("^sqlite3?://(.*)$")
  if not path or path == "" then return nil end
  path = path:match("^([^?#]+)") or path
  return M.decode(path)
end

return M
