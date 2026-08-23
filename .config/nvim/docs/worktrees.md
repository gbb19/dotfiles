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

The Git branch and worktree pickers keep their titles short. Press `?` directly
from either input or normal mode to toggle a compact contextual overlay. It
shows only the branch or worktree actions owned by this config instead of every
generic Snacks navigation, history, layout, and preview mapping.

In a trusted Git workspace, the dashboard shows a centered ` branch` line
above the Neovim version/startup-time footer. Branch discovery is asynchronous,
the complete branch name is shown, and detached/non-Git/Safe Mode workspaces
omit the line. An open dashboard refreshes after config-managed
checkout/create/rename operations and after focus, shell, or directory changes.

| Key | Action |
|---|---|
| `<CR>` | Attach the selected worktree to the current tab without restarting |
| `<C-t>` | Open or focus the selected worktree in a tab-local `tcd` workspace |
| `<C-a>` | Fetch remotes, then add an existing/new branch worktree |
| `<C-e>` | Remove a clean, inactive worktree; keep its branch |
| `<C-o>` | Restart in the selected worktree and restore that directory's session once |
| `<C-x>` | Maintenance menu: fetch remotes or preview prune |
| `<C-r>` | Refresh the worktree list and async status |

`<CR>` keeps the current Neovim process and attaches the selected worktree to
the current tab. The existing workspace is saved first, clean buffers are
released, and the tab receives the target's canonical workspace root and `tcd`.
Modified buffers, active terminal commands, pending Overseer tasks, and open
transient child views block the attach. If the target is already open in another
workspace tab, Neovim focuses that tab instead of creating a duplicate.

`<C-t>` keeps the current Neovim process and opens the selected worktree in a
separate native tab. That tab receives its own canonical workspace root and
`tcd`, while the process-global cwd remains owned by the launch workspace.
The relative subdirectory preservation used by restart-based jumps also applies
to worktree tabs. Use `]t` and `[t` to move to the next and previous native tab.
When more than one tab is open, Bufferline shows named indicators such as
`primary` and `refill-performance` on its right edge, highlights the active tab,
and appends `*` when that workspace owns a modified buffer. Plugin-owned native
tabs such as Diffview are transient children rather than workspaces: they inherit
their source root/cwd, do not add another indicator, and keep the parent workspace
indicator selected. `[t` and `]t` navigate only workspace tabs and skip these
transient views. Closing a workspace tab with `:q` also closes only its own
transient children, so a Diffview left open after `gf` cannot migrate to another
workspace tab. A new worktree tab owns its temporary
workspace placeholder immediately, so it cannot appear as `[No Name]` in another
tab. Its dashboard reuses that tab's normal window instead of opening a floating
editor/backdrop pair, so the placeholder cannot remain exposed as a one-line
split after selecting a file. Bufferline remains visible, and the placeholder is
removed after the first real file buffer enters that tab.

Use ordinary `:q` or `:quit` to close a workspace tab. When non-bang quit commands
(`:q`, `:quit`, `:qa`, `:wq`, etc.) would close the final normal window of any workspace tab
(both primary and auxiliary), the config refuses the command if that worktree still owns
modified buffers, active terminal jobs (with active child processes), or pending/running
Overseer tasks. With multiple splits, `:q` keeps its native window-only behavior.
Quit commands with a bang (`:q!`, `:qa!`, `:wq!`, `:quit!`, etc.) bypass the guard and force-close
or exit immediately. After blockers are cleared, native quit
atomically saves that worktree's editor layout, closes the tab, and removes
hidden clean buffers through the normal lifecycle. A dashboard-only or empty
tab does not overwrite its last useful snapshot. After buffer cleanup, idle LSP
clients rooted exclusively inside the closed workspace stop gracefully so their
server processes can release memory. This also applies when the primary tab
closes: its clean buffers are released while the process keeps the primary
`owner_root` identity, allowing that workspace to be opened and restored later.
Clients remain alive when they still have an attached buffer, share workspace
folders outside that root, have no concrete root, or belong to a workspace tab
that is still open.

Press `s` on any trusted workspace dashboard, use `<leader>sr`, or run
`:WorkspaceSessionRestore` to restore that root's files, nested split layout,
window views/cursors, active window, and tab-local cwd into the current tab.
Listed files that were hidden behind another buffer also return to Bufferline;
they are loaded/listed again but do not create additional windows. Only files
that occupied windows recreate the saved split layout. Bufferline pins are
stored by relative file path and restored exactly for that workspace, including
hidden pinned buffers. Existing version 1 layout-only and version 2 buffer-list
snapshots remain compatible without rewriting their process-local pin state.
Restore never creates, closes, or reorders another tab. It refuses modified
worktree buffers and validates the trusted canonical root plus every relative
file/cwd path before changing the UI. Because sessions are scoped to the
workspace root rather than a Git branch, files absent after an external branch
switch are skipped, affected splits are collapsed, missing hidden/pinned
buffers are omitted, and a missing saved cwd falls back to the workspace root.
If no saved files remain, restore keeps the current layout unchanged. Missing
paths are never recreated as empty buffers. Traversal, absolute paths, and
symlink escapes remain hard failures for the whole session.
`:WorkspaceSessionSave` is available for an explicit snapshot.
Snapshots are private atomic JSON files under Neovim's state directory; they do
not contain file contents or executable Vim commands.
Transient plugin tabs are omitted from save-all and cannot be restored over a
workspace tab accidentally.

Linked worktrees retain independent trust identities. An unknown target asks
for explicit process-only or persistent trust before it is attached or its tab
is created; Safe Mode never admits a worktree tab. Target project-local
`.nvim.lua`, `.nvimrc`, or `.exrc` files are not executed inside the existing
process. Use `<C-o>` when the target must start with its own complete project
configuration.

Bufferline, the buffer picker, alternate-buffer navigation, and cached
file/grep picker state are scoped to the active worktree tab. LSP and Gitsigns
remain buffer-rooted, while the dashboard, lualine, terminals, Git commands,
and Overseer resolve the active tab workspace. Worktrees open in another tab
show `[tab]` and cannot be removed. Deleting the last listed file buffer in a
worktree tab creates a root-owned empty buffer; it never reveals a buffer from
another worktree tab as the replacement. `<leader><leader>` ignores deleted or
otherwise unlisted alternate buffers, so it cannot reopen a buffer absent from
Bufferline.

`<leader>bo` closes only other normal, unpinned, unmodified buffers in the
current workspace. It preserves the current buffer, pinned buffers, unsaved
changes, plugin-owned result buffers, and buffers belonging to another
worktree. Use `<leader>bd` when a pinned buffer should be deleted explicitly.

The same workspace-session implementation owns both the launch workspace and
auxiliary tabs. Each canonical root gets an independent JSON snapshot; exiting
Neovim saves every trusted workspace tab, while attaching or opening a new
worktree tab first saves the source workspace. Closing or reattaching a tab
wipes its unmodified hidden worktree buffers; modified buffers remain protected
by the close guard. Restart-based `<C-o>` actions still require an isolated
workspace first, save the source root before cwd changes, and restore only into
the restarted process's current tab when explicitly requested.

Creation, removal, fetch, prune, and per-worktree status run their Git pipelines
asynchronously. Neovim remains responsive while Git validates refs, checks out
files, scans changes, contacts remotes, or deletes a large worktree. Fidget
shows an indeterminate progress lifecycle for mutating operations; the workflow
falls back to normal notifications if Fidget is unavailable.

The picker shows clean/dirty state plus upstream ahead/behind counts. It scans
once whenever the picker opens. If another process adds/removes a worktree or
creates commits while the picker remains open, `<C-r>` refreshes both the list
and these status values. Fetch from `<C-x>` performs the same fresh reopen.
The preview pane shows the full path, HEAD, upstream, status error, and the
exact locked/prunable reason supplied by Git.

Prune is deliberately two-stage. `<C-x>` → `Preview prune` first runs
`git worktree prune --dry-run --verbose` and displays Git's output in a preview.
Applying it requires another confirmation and runs plain
`git worktree prune --verbose`: it does not use `--force`, alter the expiration
policy, delete a branch, or treat an existing checkout as expired.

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
underscores, and hyphens, are limited to 32 characters, and are placed at the
same directory level as the repository (e.g. `<parent>/<repo>-<name>`).

The manager preserves the current directory relative to the active Git root.
For example, switching from:

```text
/repo/.config/nvim
```

to a worktree named `shrike02` opens:

```text
/repo-shrike02/.config/nvim
```

If that relative directory does not exist in the target branch, Neovim opens at
the target worktree root instead.

Worktrees are stored at the same directory level as the primary checkout (`<parent>/<repo>-<name>`),
completely outside the primary repository directory. In container environments (such as Dev Containers)
or when the parent directory is not writable, worktrees automatically fall back to `~/worktree/<repo>-<name>`
to prevent permission denied errors.

The jump action refuses to restart while any loaded buffer is modified. Save or
discard those changes and select the worktree again.

Lualine keeps the primary checkout implicit and only adds a compact folder
badge such as `󰉋 willow38` for a linked worktree. It sits next to the separate
` branch` component without pipe separators; full branch names are displayed.
This keeps the common case quiet and makes the exceptional
worktree context easy to spot. `<leader>gw` likewise shows the worktree name
first and its attached branch as secondary information. The statusline value
is resolved asynchronously and cached rather than spawning Git on every
render. It refreshes after config-managed branch changes, cwd/tab changes,
shell or terminal commands, and when focus returns to Neovim.

The `<leader>gc` branch picker marks attached branches with `[primary]` or
`[WT]`, followed by an asynchronously resolved `[clean]` or `[dirty]` state.
Only attached branches receive a worktree state; an unattached local branch or
remote-tracking branch has no working directory to classify. Existing upstream
divergence remains visible as `↑ahead` and `↓behind`. The picker opens from
local refs without contacting remotes. Press `<C-r>` to fetch and prune remote
refs, then refresh the branch list plus all attached worktree states while the
picker stays open.
`<leader>gc` and `<leader>gw` both display the full branch label. In `<leader>gw`,
the branch leads the row, followed by the linked-worktree name and status.
Branch metadata follows in `<leader>gc`; linked-worktree name and status follow
in `<leader>gw`. Its primary row omits the redundant worktree name because
`[primary]` already identifies that role. Full branch and path details remain
available in the preview. Both pickers use `●` for the currently active branch
or worktree; unmarked rows are inactive.

The same picker manages local branch lifecycle without taking over worktree
management:

| Key | Branch action |
|---|---|
| `<C-a>` | Fetch remotes, then create and checkout from the selected base |
| `<C-e>` | Rename the selected local branch |
| `<C-o>` | Recover a local branch from an archived deletion tag |
| `<C-x>` | Delete an unattached local branch; archive before any forced deletion |
| `<C-r>` | Fetch remotes, then refresh branches and attached-worktree status |

Creation validates the new ref name, rechecks loaded modified buffers and
`git status`, and refuses to switch when the current worktree is dirty. A
remote base creates a local tracking branch. Pressing `<CR>` on a remote-only
branch does the same automatically, using the remote branch name without its
remote prefix (for example, `origin/feature/api` becomes local `feature/api`).
Both pickers run `git fetch --all --prune` before opening their `<C-a>` creation
flow so branch and worktree creation still use current remote refs.
Rename excludes remote-tracking branches and branches attached to another
worktree. Delete requires explicit confirmation and excludes
current/attached/remote branches. It first uses `git branch -d`. If Git reports
that the branch is not fully merged, the picker shows up to 20 commits reachable
only from that branch and offers a second `Archive & Force Delete` confirmation.
That action creates a local lightweight recovery tag under
`archive/deleted/<branch>/<UTC timestamp>-<commit>` and verifies that the branch
tip did not move before running `git branch -D`. Recovery tags are not pushed
automatically. Restore a branch inside Neovim with `<leader>gc` → `<C-o>`,
select the archive, then accept the original branch name or enter a new one.
Recovery refuses to overwrite an existing local branch, keeps the archive tag,
and does not checkout automatically; select the restored branch in `<leader>gc`
and press `<CR>` when ready. The equivalent command-line operation is:

```sh
git switch -c <branch> <archive-tag>
```

There is no remote-delete action.

Pressing `<CR>` on a branch attached to another worktree restarts Neovim there
instead of attempting `git checkout` and surfacing Git's "already checked out"
error. Unattached branches keep the normal checkout behavior. After a checkout,
cached `<leader>ff` and `<leader>fg` results are discarded so the next search
reflects the files in the new branch.

Before changing cwd, the manager saves the source canonical workspace session.
Because session identity comes from the registered root rather than cwd, source
buffers cannot be written into the target worktree's snapshot. The new Neovim
server loads the config from scratch, so LSP clients, buffers, watchers, and
plugin process state do not leak across worktrees.

Normal `<CR>` keeps the dashboard-first startup. `<C-o>` adds a canonical,
target-specific one-shot handoff; the restarted process consumes and clears it
before project config loads, then the workspace-session owner restores only
that worktree into the current tab. The target must already be trusted. If it opens in Workspace
Safe Mode, the request is discarded instead of surviving into a later restart
or child process.

## Backlog

### Initial feature

- [x] Parse `git worktree list --porcelain -z`, including detached and locked
  worktrees.
- [x] Distinguish the primary checkout from the currently active worktree.
- [x] Preserve a subproject cwd across worktrees.
- [x] Create local, remote-tracking, and new branch worktrees.
- [x] Generate branch-independent directory names with a custom-name prompt.
- [x] Store worktrees at the same directory level as the primary checkout (`<parent>/<repo>-<name>`).
- [x] Restart through Neovim 0.12's native `:restart`.
- [x] Preserve canonical workspace-session ownership across the cwd change.
- [x] Block restart with modified buffers.
- [x] Refuse removal of primary, active, or dirty worktrees.
- [x] Create worktrees asynchronously without blocking during checkout.
- [x] Remove worktrees asynchronously without blocking Neovim's UI.
- [x] Show Fidget progress with notification fallback for create/remove.

### Next

- [x] Attach a trusted worktree to the current tab with `<CR>` without
  restarting, while isolating buffers, picker state, and workspace-session ownership.
- [x] Open or focus a trusted worktree in a separate tab-local `tcd` workspace
  with `<C-t>`.
- [x] Show dirty/ahead/behind status asynchronously in the picker.
- [x] Add an explicit fetch action before creating from a remote branch.
- [x] Add safe `git worktree prune` support with a preview.
- [x] Allow choosing a base revision when creating a new branch.
- [x] Surface locked/prunable reasons in a preview pane.
- [x] Restore a worktree-specific session after restart when explicitly
  requested.

### Later

- [ ] Add per-language recommendations for excluding nested `.worktrees/` from
  broad LSP and file-watcher configurations.

## Safety notes

- The manager never uses `--force` for worktree removal.
- Removing a worktree does not delete its branch.
- Avoid `git clean -dffx` in the primary checkout: double force can remove
  nested repositories, including `.worktrees/`.
- A nested `.worktrees/` layout is convenient, but language servers that ignore
  Git excludes may still scan it from the primary checkout.
