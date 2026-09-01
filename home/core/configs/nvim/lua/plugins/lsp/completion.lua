local M = {}
local cached_context
local last_bufnr
local last_tick
local last_cursor

---@return integer[]
function M.buffer_completion_bufnrs()
  local current = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(current) then return {} end

  local current_filetype = vim.bo[current].filetype
  local current_tab = vim.api.nvim_get_current_tabpage()
  local tabs = require("core.workspace_tabs")

  return vim.tbl_filter(function(bufnr)
    if
      not vim.api.nvim_buf_is_valid(bufnr)
      or not vim.api.nvim_buf_is_loaded(bufnr)
      or not vim.bo[bufnr].buflisted
      or vim.bo[bufnr].buftype ~= ""
      or vim.bo[bufnr].filetype ~= current_filetype
      or vim.b[bufnr].workspace_security_quarantined == true
      or vim.b[bufnr].workspace_security_git_editor_artifact == true
      or not tabs.buffer_belongs(bufnr, current_tab)
    then
      return false
    end

    local name = vim.api.nvim_buf_get_name(bufnr)
    return not name:match("^[%a][%w+.-]*://") and not name:match("node_modules")
  end, vim.api.nvim_list_bufs())
end

local function context_bufnr(context)
  local bufnr = context and context.bufnr
  if type(bufnr) == "number" and vim.api.nvim_buf_is_valid(bufnr) then return bufnr end
  return vim.api.nvim_get_current_buf()
end

local function is_http_context(context)
  local filetype = vim.bo[context_bufnr(context)].filetype
  return filetype == "http" or filetype == "rest"
end

local function should_auto_show_kulala(context, items) return false end

function M.detect_sql_context(bufnr, row, col, line)
  local line_before = line:sub(1, col)
  if line_before:match('[%w_%-"]+%.[%w_]*$') then return "column" end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row, false)
  lines[#lines] = line_before
  local text = table.concat(lines, "\n"):gsub("%-%-[^\n]*", ""):gsub("/%*.-%*/", "")

  local last_semi = text:match(".*;()%s*")
  if last_semi then text = text:sub(last_semi) end

  local tokens = {}
  for token in text:gmatch("[%w_]+") do
    table.insert(tokens, token)
  end

  if #tokens == 0 then return "keyword" end

  local ends_with_word = line_before:match("[%w_]$") ~= nil
  local prev_token_idx = ends_with_word and (#tokens - 1) or #tokens

  if prev_token_idx < 1 then return "keyword" end

  local prev_token = tokens[prev_token_idx]:upper()

  local table_keywords = {
    FROM = true,
    JOIN = true,
    INTO = true,
    UPDATE = true,
    TABLE = true,
    TRUNCATE = true,
  }

  local column_keywords = {
    SELECT = true,
    WHERE = true,
    SET = true,
    HAVING = true,
    ON = true,
    BY = true,
    AND = true,
    OR = true,
  }

  if table_keywords[prev_token] then
    return "table"
  elseif column_keywords[prev_token] then
    return "column"
  end

  return "keyword"
end

function M.get_sql_context_cached()
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= "sql" then return "keyword" end

  local cursor = vim.api.nvim_win_get_cursor(0)
  local tick = vim.b[bufnr].changedtick
  if
    last_bufnr == bufnr
    and last_tick == tick
    and last_cursor
    and last_cursor[1] == cursor[1]
    and last_cursor[2] == cursor[2]
  then
    return cached_context
  end

  last_bufnr = bufnr
  last_tick = tick
  last_cursor = cursor
  cached_context = M.detect_sql_context(bufnr, cursor[1], cursor[2], vim.api.nvim_get_current_line())
  return cached_context
end

function M.setup(blink)
  blink.setup({
    appearance = {
      use_nvim_cmp_as_default = true,
      nerd_font_variant = "mono",
      kind_icons = {
        Text = "󰉿",
        Method = "󰆧",
        Function = "󰊕",
        Constructor = "",
        Field = "󰜢",
        Variable = "󰏿",
        Class = "󰌗",
        Interface = "",
        Module = "",
        Property = "󰜢",
        Unit = "󰑭",
        Value = "󰎠",
        Enum = "",
        Keyword = "󰌋",
        Snippet = "",
        Color = "󰏘",
        File = "󰈙",
        Reference = "󰈇",
        Folder = "󰉋",
        EnumMember = "",
        Constant = "󰏿",
        Struct = "󰙅",
        Event = "",
        Operator = "󰆕",
        TypeParameter = "󰅲",
      },
    },
    keymap = {
      preset = "default",
      ["<Tab>"] = { "accept", "fallback" },
      -- Some terminal/GUI combinations encode Ctrl-Space as Ctrl-@, <C-space>, or <C-Space>.
      -- Keep all spellings so manual completion works reliably across all terminals.
      ["<C-@>"] = { "show", "show_documentation", "hide_documentation" },
      ["<C-space>"] = { "show", "show_documentation", "hide_documentation" },
      ["<C-Space>"] = { "show", "show_documentation", "hide_documentation" },
    },
    sources = {
      default = { "lazydev", "lsp", "path", "snippets", "buffer" },
      per_filetype = {
        sql = { "sql_columns", "sql_tables", "sql_keywords", "snippets", "buffer" },
        http = { "kulala_graphql", inherit_defaults = true },
        rest = { "kulala_graphql", inherit_defaults = true },
      },
      providers = {
        lsp = {
          -- kulala-core spawns an asynchronous process for each completion.
          -- Treat that HTTP/REST path as async so Blink's normal two-second
          -- synchronous timeout cannot publish an empty terminal result before
          -- the real response arrives.
          async = is_http_context,
          enabled = function() return not require("plugins.kulala.graphql").is_context() end,
        },
        kulala_graphql = {
          name = "Kulala GraphQL",
          module = "plugins.kulala.completion",
          score_offset = 120,
          async = true,
        },
        lazydev = {
          name = "LazyDev",
          module = "lazydev.integrations.blink",
          score_offset = 100,
        },
        sql_columns = {
          name = "SQL Columns",
          module = "plugins.database.columns",
          score_offset = 100,
          -- Column metadata comes from a database CLI process. Let keyword and
          -- buffer results render while that process is still running.
          async = true,
          opts = {},
        },
        sql_tables = {
          name = "SQL Tables",
          module = "plugins.database.tables",
          score_offset = 100,
          -- A schema scan may take longer than Blink's synchronous provider
          -- window, especially over a remote database connection.
          async = true,
          opts = {},
        },
        sql_keywords = {
          name = "SQL Keywords",
          module = "plugins.database.keywords",
          score_offset = 100,
          opts = {},
        },
        buffer = {
          enabled = function() return not require("plugins.kulala.graphql").is_context() end,
          opts = {
            get_bufnrs = M.buffer_completion_bufnrs,
          },
        },
      },
    },
    completion = {
      list = {
        selection = {
          preselect = true,
          auto_insert = false,
        },
      },
      menu = {
        border = "rounded",
        -- Keep manual completion everywhere else. HTTP/REST completion is
        -- process-backed and may arrive after Blink has closed its temporary
        -- Loading view, so reopen only for real Kulala results.
        auto_show = should_auto_show_kulala,
        draw = {
          columns = {
            { "kind_icon", "label", "label_description", gap = 1 },
            { "description" },
          },
          components = {
            label = { width = { fill = true } },
            label_description = {
              width = { max = 30 },
              ellipsis = true,
              text = function(ctx)
                if ctx.source_id == "path" and ctx.item and ctx.item.data and ctx.item.data.full_path then
                  local dir = vim.fs.dirname(ctx.item.data.full_path)
                  if dir and dir ~= "" then
                    local rel = vim.fn.fnamemodify(dir, ":~:.")
                    return (rel and rel ~= "" and rel ~= ".") and (rel .. "/") or "./"
                  end
                end
                return ctx.label_description or ""
              end,
              highlight = "BlinkCmpLabelDescription",
            },
            description = {
              ellipsis = true,
              text = function(ctx) return ctx.item.detail or "" end,
              highlight = "BlinkCmpLabelDetail",
            },
          },
        },
      },
      documentation = { window = { border = "rounded" } },
      ghost_text = {
        enabled = true,
        show_with_menu = false,
      },
    },
    signature = {
      enabled = true,
      window = {
        border = "rounded",
        show_documentation = false,
      },
    },
    fuzzy = {
      sorts = {
        function(a, b)
          local sql_sources = { sql_columns = true, sql_tables = true, sql_keywords = true }
          if not sql_sources[a.source_id] or not sql_sources[b.source_id] then return end

          local context = M.get_sql_context_cached()
          local priorities = context == "column" and { sql_columns = 3, sql_keywords = 2, sql_tables = 1 }
            or context == "table" and { sql_tables = 3, sql_keywords = 2, sql_columns = 1 }
            or { sql_keywords = 3, sql_columns = 2, sql_tables = 1 }
          local a_priority = priorities[a.source_id] or 0
          local b_priority = priorities[b.source_id] or 0
          if a_priority ~= b_priority then return a_priority > b_priority end
        end,
        "exact",
        "score",
        "sort_text",
        "kind",
        "label",
      },
    },
  })
end

return M
