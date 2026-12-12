# Workspace Safe Mode

Neovim classifies the current workspace before project-triggered tooling is
loaded. The nearest parent containing a `.git` file or non-empty directory is
the workspace root; an empty `.git` placeholder is ignored. Outside Git, the
launch directory is the workspace. Linked Git worktrees therefore have
independent trust identities.

On a fresh launch with an explicit file argument, that file defines the
workspace even when the shell's cwd is inside another Git checkout. For
example, running `nvim ~/Documents/Project.md` from a repository opens the file
directly, then aligns cwd with the file's workspace at the matching
`BufReadPost`, registered by the earliest boundary callback before project
tooling attaches. Opening the same path later with `:edit` still crosses the
isolation boundary. Config-managed restarts use their new cwd instead,
consuming a one-shot restart marker before plugins load so stale argv from the
previous workspace cannot take precedence.
The validated linked-worktree `COMMIT_EDITMSG` exception retains the worktree
cwd during a fresh Git editor launch instead of treating the external gitdir as
a standalone workspace.

An unknown workspace starts in Safe Mode and shows a picker after the UI is
ready:

- **Open safely** keeps the current process restricted.
- **Trust once & restart** passes a random, single-use grant to the restarted
  Neovim process through stable state storage shared across the old and new
  process at `stdpath("state")/workspace-security/session-grants`. The grant
  file is mode `0600`, expires after 60 seconds, is consumed atomically before
  plugins load, and its nonce is removed from the child environment
  immediately. Config-controlled restarts renew it with a fresh single-use
  grant; a raw built-in `:restart` intentionally asks again.
- **Always trust & restart** records the exact canonical path in
  `stdpath("state")/workspace-trust.json`.
- **Quit** exits without trusting the workspace.

Explicitly changing to a different workspace still restarts Neovim so tooling
from the old workspace is torn down before the new path is classified.
`DirChangedPre` preserves the source session before cwd changes. Modified
buffers, mixed workspaces, or a failed session save block the transition.
`DirChanged` then restores the global, tab and window directories. Within a
non-Git workspace, ordinary subdirectories share the launch root. A nested
checkout has its own trust decision. Session restore skips saved files that
now belong to a nested checkout and falls back to the workspace root if the
saved directory belongs to that checkout.

The worktree manager has one narrower trusted exception: `<leader>gw` then
`<C-t>` may register an exact Git worktree root to a native tab and apply
`tcd`. Registration happens before that tab reads project files, requires an
explicit process-only or persistent trust decision, and never executes the
target's project-local configuration in the already-running process. Ordinary
cross-workspace edits and directory changes still use the isolated/restart
boundaries below.

Opening a file whose resolved workspace differs from the active workspace takes
an isolated path instead. The outer process detects it at `BufReadPre`, marks
the temporary buffer as unlisted `nofile` quarantine so LSP, Tree-sitter,
Gitsigns and filetype tooling ignore it, then removes that buffer and opens the
path in a nested Neovim process inside a floating terminal. The child starts
with the target workspace as its cwd and performs its own Safe Mode/trust
classification. The outer process keeps its cwd, buffers, modified changes and
canonical workspace-session identity unchanged. Exit the nested editor with `:q`; its terminal
closes automatically.

Canonical paths inside Neovim's private, process-scoped `stdpath("run")` are
treated as internal artifacts rather than workspaces. This supports temporary
files explicitly owned by the config or a plugin. Existing symlinks are
resolved before this check, so a link escaping the runtime directory still
crosses the normal workspace boundary.

Git stores a linked worktree's `COMMIT_EDITMSG` under the primary checkout's
`.git/worktrees/<name>` directory. Neovim keeps this exact file in the current
editor instead of opening an isolated child, but only after the worktree's
`.git` pointer and the gitdir's reverse pointer agree. The buffer remains
writable for `git commit --edit`, while modelines, EditorConfig, persistent
undo, swap files, formatting, LSP, Tree-sitter, and Gitsigns are disabled.
Other files in the external gitdir still cross the normal workspace boundary.

Configured database queries do not use that exception: query and EXPLAIN output
is stored in unlisted `nofile` buffers named with `database-result://` URIs.
Result history therefore remains in memory for the current Neovim process and
never enters workspace classification.

## Safe Mode boundary

Safe Mode keeps normal file editing, Oil, buffer navigation, Snacks file search,
and live grep available. It disables automatic or configured project tooling:

- project-local Neovim configuration
- modelines and EditorConfig
- LSP and completion servers
- Tree-sitter and Tree-sitter context
- Gitsigns and Git pickers/worktree management
- Conform and format-on-save
- database tooling, Kulala, DAP, Overseer, Diffview, and workspace session persistence
- configured workspace shell terminal and `.env` loading

The isolated nested-Neovim float is allowed because it starts a separate
process which classifies the target workspace before loading project tooling.
It does not grant trust to the target path.

`<leader>gw` remains available in a linked worktree only as a restricted
"return to primary" action. It parses and validates the standard `.git` pointer
without starting Git; creating, removing, or listing other worktrees still
requires trust.

This process separation protects the outer editor state and session; it is not
an operating-system sandbox. Explicit built-in commands such as `:terminal`,
`:!`, or arbitrary `:lua` still do what the user requests. Inspect hostile
repositories in a container or VM when an OS-level boundary is required.

## Commands

```vim
:WorkspaceStatus
:WorkspaceTrustOnce
:WorkspaceTrust
:WorkspaceSafe
:WorkspaceForget
:WorkspaceTrustList
```

Trust commands target the active tab's canonical workspace root.
`WorkspaceSafe` forces Safe Mode for the restart and keeps persistent trust.
`WorkspaceForget` removes persistent trust for that exact root.

`WorkspaceTrustList` shows every persistently trusted canonical path and asks
for confirmation before removing the selected entry. Removing the current
workspace restarts it in Safe Mode.

Trust is path-based, not a hash of the repository. Changes made inside an
already trusted directory do not prompt again. Project-local `.nvim.lua` files
retain their separate content-hash review after the workspace itself is trusted.

Persistent updates take an exclusive lock, re-read the latest JSON while
holding it, and atomically replace the database. This prevents two Neovim
instances from silently overwriting each other's trust changes.
