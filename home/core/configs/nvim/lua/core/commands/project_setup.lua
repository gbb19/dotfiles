-- Keep the new-project guide available inside every workspace, including Safe Mode.
local M = {}

local topics = {
  db = "## Database",
  task = "## Tasks",
  languages = "## Languages",
  python = "## Python",
  hurl = "## Hurl",
}
local topic_names = { "db", "task", "languages", "python", "hurl" }

local windows = setmetatable({}, { __mode = "k" })

function M.open(topic)
  topic = topic or ""
  if topic ~= "" and not topics[topic] then
    require("core.notify").notify("project_setup_unknown_topic", topic, { title = "Project Setup" })
    return
  end

  local path = vim.fs.joinpath(vim.fn.stdpath("config"), "docs", "new-project.md")
  if vim.fn.filereadable(path) ~= 1 then
    require("core.notify").notify("project_setup_missing_guide", path, { title = "Project Setup" })
    return
  end
  local lines = vim.fn.readfile(path)
  local tab = vim.api.nvim_get_current_tabpage()
  local previous = windows[tab]
  if previous and vim.api.nvim_win_is_valid(previous) then vim.api.nvim_win_close(previous, true) end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.b[buf].workspace_security_internal = true
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modeline = false
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "markdown"

  local width = math.min(100, math.max(1, vim.o.columns - 4))
  local height = math.min(math.max(#lines, 1), math.max(1, vim.o.lines - 6))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Project Setup ",
    title_pos = "center",
    footer = " q / Esc: close · :ProjectSetup db|task|languages|python|hurl ",

    footer_pos = "center",
  })
  windows[tab] = win
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].foldenable = false

  if topic ~= "" then
    for index, line in ipairs(lines) do
      if line == topics[topic] then
        vim.api.nvim_win_set_cursor(win, { index, 0 })
        break
      end
    end
  end

  local function close()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  local map_opts = { silent = true, desc = "Close Project Setup" }
  map_opts.buffer = buf
  vim.keymap.set("n", "q", close, map_opts)
  vim.keymap.set("n", "<Esc>", close, map_opts)
  return win, buf
end

vim.api.nvim_create_user_command("ProjectSetup", function(opts) M.open(opts.args) end, {
  nargs = "?",
  complete = function(arglead)
    return vim.tbl_filter(function(name) return vim.startswith(name, arglead) end, topic_names)
  end,
  desc = "Show new-project setup guide",
})

return M
