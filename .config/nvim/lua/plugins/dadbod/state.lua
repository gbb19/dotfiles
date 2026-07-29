local M = {}

---@class DadbodResultOwner
---@field key string
---@field source_buf integer|nil
---@field source_path string
---@field counter integer
---@field entries DadbodResultEntry[]
---@field active DadbodResultEntry|nil

---@class DadbodResultEntry
---@field bufnr integer
---@field counter integer
---@field title string
---@field filetype "dbout"|"explain"
---@field runtime string
---@field owner DadbodResultOwner

---@type table<string, DadbodResultOwner>
M.owners = {}

---@type table<integer, DadbodResultEntry>
M.entries_by_buf = {}

---@type table<string, boolean>
M.user_closed_by_sql = {}

M.is_deleting_result = false

return M
