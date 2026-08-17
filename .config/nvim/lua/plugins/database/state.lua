-- Process-local database result and pane state.

local M = {}

---@class DatabaseResultOwner
---@field key string
---@field source_buf integer|nil
---@field source_path string
---@field counter integer
---@field pending table<integer, boolean>
---@field entries DatabaseResultEntry[]
---@field active DatabaseResultEntry|nil

---@class DatabaseResultRequest
---@field owner DatabaseResultOwner
---@field counter integer

---@class DatabaseResultEntry
---@field bufnr integer
---@field counter integer
---@field title string
---@field filetype "database_result"|"database_explain"
---@field runtime string
---@field output_bytes integer
---@field owner DatabaseResultOwner

---@type table<string, DatabaseResultOwner>
M.owners = {}

---@type table<integer, DatabaseResultEntry>
M.entries_by_buf = {}

---@type table<string, boolean>
M.user_closed_by_sql = {}

M.is_deleting_result = false

return M
