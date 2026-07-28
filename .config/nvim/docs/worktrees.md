# Native Neovim Git Worktrees

This workflow keeps each worktree in a fresh Neovim server without depending on
tmux, a shell wrapper, or a particular terminal emulator. Neovim 0.12's native
`:restart` command starts the new server and reattaches the existing terminal
UI.

## Usage

Start Neovim normally from the directory that should be preserved as the
workspace:

```sh
cd /path/to/project/subproject
nvim
```

Inside Neovim, use `<leader>gw` or `:GitWorktrees`.

| Key | Action |
|---|---|
| `<CR>` | Restart Neovim in the selected worktree |
| `<M-a>` | Select an existing local/remote branch, then name its worktree |
| `<M-n>` | Create a new branch from `HEAD`, then name its worktree |
| `<M-p>` | Restart in the primary worktree |
| `<M-d>` | Remove a clean, inactive worktree; keep its branch |

Creation and removal run their Git pipelines asynchronously. Neovim remains
responsive while Git validates refs, checks out files, scans changes, or
deletes a large worktree. Fidget shows an indeterminate progress lifecycle for
both operations; the workflow falls back to normal notifications if Fidget is
unavailable. The removal picker reopens only after the operation succeeds.

After switching, use `<leader>tt` or `:WorkspaceTerminal` to open a large
floating terminal. Its shell starts in Neovim's current workspace inside the
selected worktree, so project commands such as `pnpm install` do not need a
manual `cd`. Press `<leader>tt` again from normal or terminal mode to hide it.
The terminal prefers `zsh` from `PATH`; environments without zsh fall back to
Neovim's configured `shell`. Snacks' terminal also uses a double `<Esc>` to
leave terminal-input mode.

When creating a worktree, the name prompt proposes a branch-independent short
name such as `shrike02` or `otter47`. Press Enter to accept it, or replace it
with a custom name. Custom names may contain letters, numbers, dots,
underscores, and hyphens, are limited to 32 characters, and always represent
exactly one directory below `.worktrees/`.

The manager preserves the current directory relative to the active Git root.
For example, switching from:

```text
/repo/.config/nvim
```

to a worktree named `shrike02` opens:

```text
/repo/.worktrees/shrike02/.config/nvim
```

If that relative directory does not exist in the target branch, Neovim opens at
the target worktree root instead.

Worktrees are stored under the primary checkout's `.worktrees/` directory. The
manager adds `.worktrees/` to the repository-local `.git/info/exclude` before
creating the first worktree, so the policy is local and does not modify the
project's committed `.gitignore`.

The jump action refuses to restart while any loaded buffer is modified. Save or
discard those changes and select the worktree again.

Lualine keeps the primary checkout implicit and only adds a compact folder
badge such as `󰉋 willow38` for a linked worktree. It sits next to the separate
` branch` component without pipe separators; long branch names are shortened
in the middle. This keeps the common case quiet and makes the exceptional
worktree context easy to spot. `<leader>gw` likewise shows the worktree name
first and its attached branch as secondary information. The statusline value
is resolved asynchronously, cached, and refreshed after a cwd change rather
than spawning Git on every render.

The `<leader>gc` branch picker marks attached branches with `[primary]` or
`[WT]`. Pressing `<CR>` on a branch attached to another worktree restarts
Neovim there instead of attempting `git checkout` and surfacing Git's
"already checked out" error. Unattached branches keep the normal checkout
behavior. After a checkout, cached `<leader>ff` and `<leader>fg` results are
discarded so the next search reflects the files in the new branch.

Before changing cwd, the manager asks auto-session to save the source session
and temporarily disables its exit autosave. This prevents source buffers from
being written into the target worktree's session after cwd changes. The new
Neovim server loads the config from scratch, so LSP clients, buffers, watchers,
and plugin process state do not leak across worktrees.

## Backlog

### Initial feature

- [x] Parse `git worktree list --porcelain -z`, including detached and locked
  worktrees.
- [x] Distinguish the primary checkout from the currently active worktree.
- [x] Preserve a subproject cwd across worktrees.
- [x] Create local, remote-tracking, and new branch worktrees.
- [x] Generate branch-independent directory names with a custom-name prompt.
- [x] Keep `.worktrees/` in the repository-local Git exclude file.
- [x] Restart through Neovim 0.12's native `:restart`.
- [x] Preserve auto-session ownership across the cwd change.
- [x] Block restart with modified buffers.
- [x] Refuse removal of primary, active, or dirty worktrees.
- [x] Create worktrees asynchronously without blocking during checkout.
- [x] Remove worktrees asynchronously without blocking Neovim's UI.
- [x] Show Fidget progress with notification fallback for create/remove.

### Next

- [ ] Show dirty/ahead/behind status asynchronously in the picker.
- [ ] Add an explicit fetch action before creating from a remote branch.
- [ ] Add safe `git worktree prune` support with a preview.
- [ ] Allow choosing a base revision when creating a new branch.
- [ ] Surface locked/prunable reasons in a preview pane.

### Later

- [ ] Add per-language recommendations for excluding nested `.worktrees/` from
  broad LSP and file-watcher configurations.
- [ ] Restore a worktree-specific session after restart when explicitly
  requested.

## Safety notes

- The manager never uses `--force` for worktree removal.
- Removing a worktree does not delete its branch.
- Avoid `git clean -dffx` in the primary checkout: double force can remove
  nested repositories, including `.worktrees/`.
- A nested `.worktrees/` layout is convenient, but language servers that ignore
  Git excludes may still scan it from the primary checkout.
