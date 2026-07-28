# Workspace Safe Mode

Neovim classifies the current workspace before project-triggered tooling is
loaded. The nearest parent containing a `.git` file or directory is the
workspace root; outside Git, the launch directory is the workspace. Linked Git
worktrees therefore have independent trust identities.

An unknown workspace starts in Safe Mode and shows a picker after the UI is
ready:

- **Open safely** keeps the current process restricted.
- **Trust once & restart** passes a random, single-use grant to the restarted
  Neovim process. The grant is consumed before plugins load and is removed from
  the child environment immediately. Config-controlled restarts renew it with a
  fresh single-use grant; a raw built-in `:restart` intentionally asks again.
- **Always trust & restart** records the exact canonical path in
  `stdpath("state")/workspace-trust.json`.
- **Quit** exits without trusting the workspace.

Changing to a different workspace restarts Neovim so tooling from the old
workspace is torn down before the new path is classified. `DirChangedPre`
preserves the source session before cwd changes. Opening a file whose resolved
workspace differs from the active workspace is detected at `BufReadPre`, then
marked as a temporary `nofile` quarantine which LSP, Tree-sitter, Gitsigns and
filetype tooling must ignore, then reopened only after the new Neovim process
has classified that workspace. This avoids executing tooling and avoids
surfacing an autocmd stack trace. If modified buffers prevent an immediate
restart, the quarantine remains active and Neovim asks the user to save before
retrying.

## Safe Mode boundary

Safe Mode keeps normal file editing, Oil, buffer navigation, Snacks file search,
and live grep available. It disables automatic or configured project tooling:

- project-local Neovim configuration
- modelines and EditorConfig
- LSP and completion servers
- Tree-sitter and Tree-sitter context
- Gitsigns and Git pickers/worktree management
- Conform and format-on-save
- Dadbod, Kulala, DAP, Overseer, Diffview, and auto-session
- configured workspace terminal and `.env` loading

`<leader>gw` remains available in a linked worktree only as a restricted
"return to primary" action. It parses and validates the standard `.git` pointer
without starting Git; creating, removing, or listing other worktrees still
requires trust.

This is a guard around the configured workflow, not an operating-system
sandbox. Explicit built-in commands such as `:terminal`, `:!`, or arbitrary
`:lua` still do what the user requests. Inspect hostile repositories in a
container or VM when an OS-level boundary is required.

## Commands

```vim
:WorkspaceStatus
:WorkspaceTrustOnce
:WorkspaceTrust
:WorkspaceSafe
:WorkspaceForget
:WorkspaceTrustList
```

`WorkspaceSafe` forces Safe Mode only for the current Neovim process and does
not erase persistent trust. `WorkspaceForget` removes persistent trust for the
current exact path.

`WorkspaceTrustList` shows every persistently trusted canonical path and asks
for confirmation before removing the selected entry. Removing the current
workspace restarts it in Safe Mode.

Trust is path-based, not a hash of the repository. Changes made inside an
already trusted directory do not prompt again. Project-local `.nvim.lua` files
retain their separate content-hash review after the workspace itself is trusted.

Persistent updates take an exclusive lock, re-read the latest JSON while
holding it, and atomically replace the database. This prevents two Neovim
instances from silently overwriting each other's trust changes.
