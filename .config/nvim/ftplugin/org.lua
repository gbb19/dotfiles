-- Orgmode owns parsing and editing semantics; keep only local display policy.

if not require("core.workspace_security").is_buffer_allowed() then return end

vim.opt_local.conceallevel = 2
vim.opt_local.concealcursor = "nc"
