-- Set leader keys (must be set before any keymaps/plugins are loaded)
vim.g.mapleader = " "
vim.g.maplocalleader = ","

-- Line numbers
vim.opt.number = true
vim.opt.relativenumber = true

-- Tabs & Indentation
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.smartindent = true

-- Use the same line alignment in native diff windows, Diffview, Gitsigns,
-- and the temporary source-buffer review highlights.
require("core.diff").setup()

-- Search settings
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.hlsearch = true

-- Split windows
vim.opt.splitright = true
vim.opt.splitbelow = true

-- Scroll margins (keep space at top/bottom/sides when scrolling)
vim.opt.scrolloff = 8
vim.opt.sidescrolloff = 8

-- Performance & System
vim.opt.termguicolors = true
vim.opt.clipboard = "unnamedplus"

-- Use OSC 52 for copying from SSH and container sessions, including `docker exec`.
-- OSC 52 paste requires a terminal response, which many terminals intentionally
-- do not provide. Use the terminal's paste key instead (Cmd/Ctrl-V or
-- Ctrl-Shift-V). Set NVIM_OSC52_PASTE=1 only when the terminal supports reads.
-- Set NVIM_FORCE_OSC52=1 for container runtimes without standard marker files.
local is_container = vim.uv.fs_stat("/.dockerenv") ~= nil
  or vim.uv.fs_stat("/run/.containerenv") ~= nil
local use_osc52 = vim.env.SSH_TTY ~= nil
  or vim.env.SSH_CONNECTION ~= nil
  or is_container
  or vim.env.NVIM_FORCE_OSC52 == "1"
if use_osc52 then
  local osc52_ok, osc52 = pcall(require, "vim.ui.clipboard.osc52")
  if osc52_ok then
    local use_osc52_paste = vim.env.NVIM_OSC52_PASTE == "1"
    if not use_osc52_paste then
      -- Keep normal y/p operations on Neovim's local registers. Pasting from
      -- the host clipboard is handled by the terminal, so `p` never queries
      -- OSC 52 and cannot block waiting for a response.
      vim.opt.clipboard = ""
      -- In remote sessions, make the usual yank command copy to the host
      -- clipboard without requiring the `"+y` register prefix.
      vim.keymap.set({ "n", "x" }, "y", '"+y', { desc = "Yank to host clipboard" })
    end
    vim.g.clipboard = {
      name = "OSC 52",
      copy = {
        ["+"] = osc52.copy("+"),
        ["*"] = osc52.copy("*"),
      },
      paste = {
        ["+"] = use_osc52_paste and osc52.paste("+") or function() return {} end,
        ["*"] = use_osc52_paste and osc52.paste("*") or function() return {} end,
      },
    }
  end
end

vim.opt.mouse = "a"
vim.opt.updatetime = 250
vim.opt.signcolumn = "yes"
vim.opt.cmdheight = 0
vim.opt.timeoutlen = 300
vim.opt.cursorline = true -- Highlight the current line
vim.opt.pumheight = 10    -- Limit completion menu to 10 items max
-- Native exrc prompting is replaced by core.project_config's review popup.
vim.opt.exrc = false
vim.opt.undofile = true   -- Persist undo history across sessions (stored in ~/.local/state/nvim/undo/)
-- Terminals are transient processes. Serializing them can leave a session with
-- `setlocal buftype=terminal`, which fails when the original shell cannot be
-- recreated (commonly after resuming a worktree in another container).
vim.opt.sessionoptions = "blank,buffers,curdir,folds,help,tabpages,winsize,winpos,localoptions,globals"
vim.opt.autoread = true   -- Automatically reload files changed on disk
-- vim.opt.spell     = true
-- vim.opt.spelllang = { "en" }


-- Disable legacy system providers (increases startup speed and cleans checkhealth)
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
