# Persistent Diffview code reviews

Diffview branch and working-tree views keep reviewed-file state across closing
the view and restarting Neovim. State is isolated by Git common directory,
current branch, and the comparison passed to `:DiffviewOpen`, such as
`origin/main...`.

## Usage

| Context | Key | Action |
|---|---|---|
| File panel | `v` | Toggle the selected file's reviewed state |
| Diff buffer | `<leader>v` | Toggle the open file's reviewed state |
| Source workspace or Diffview | `<leader>gV` | Toggle review highlights for every file in the active review |
| Either | `<M-u>` | Select from the remaining unreviewed files |
| Either | `<M-r>` | Resume the last file, falling back to the first unreviewed file |

The file panel shows a check mark beside reviewed entries and a
`Review <reviewed>/<total>` counter. Marking a file advances to and highlights
the next unreviewed entry while keeping focus in the file panel, instead of
cycling through files that are already complete.

Diff windows always open with folding disabled, so branch diffs, working-tree
diffs, and file or line history show the full file without requiring `zR`.

`<leader>gD`, `<leader>gov`, and `<leader>gm` start a temporary highlight session
in the source workspace. Inline diffs appear when you open a file with `gf` or
normal buffer navigation, and in the `<leader>ff` and `<leader>fg` previews.
`<leader>gD` compares the current file contents against `HEAD` to show the
combined staged and unstaged changes. Before the first commit it compares
against an empty tree. `<leader>gov` uses the selected branch's merge base,
and `<leader>gm` uses the selected commit's first parent.
Added and appended lines use `DiffAdd`, changed lines use
`DiffChange`/`DiffText`, and removed source lines appear as read-only
`DiffDelete` virtual lines above the corresponding location.

The highlight session follows unsaved buffer edits and refreshes when Diffview
reports updated files. Closing the view with `<leader>gx`, `:DiffviewClose`, or
its normal tab lifecycle removes every highlight and virtual line belonging to
that review. While the view remains open, `<leader>gV` hides or restores the
highlight and virtual lines for every loaded file in that review. The toggle
works from either the source workspace or its Diffview tab.
Sessions are scoped by canonical worktree root, so reviews in other workspace
tabs remain independent.

During a refresh, highlighting waits until both the base revision and renamed
file paths are resolved. Toggling highlights while Git is still discovering
renames cannot temporarily compare a renamed file against an empty base.

`<leader>gl` opens Diffview's Git `-L` history for the cursor line. Focus stays
in the history panel so commits can be traversed immediately with `j`/`k`, while
the diff windows center the traced source line using normalized text and nearby
context. The patch hunk position remains the fallback when that line's text
changed. Historical line numbers may differ from the current working-tree line.

Diffview keeps its upstream native-tab lifecycle, but each tab is registered as
a transient child of the workspace that opened it. Bufferline therefore shows
only the parent workspace indicator, `[t`/`]t` skip Diffview tabs, and editor
sessions omit them. Mapped actions use independent workspace-scoped slots, so
working-tree diff, line/file/project history, branch review/history, and
current-line feature review can remain open together. Repeating one action
opens its latest source context before closing that action's previous view;
views belonging to other actions or worktrees remain untouched.

Async repository/branch discovery and picker previews are owned by the source
workspace as well, so starting `<leader>gov`, `<leader>goh`, or `<leader>gm`
in another worktree does not cancel an in-flight action in the first one.
`gf` resolves the registered Diffview parent directly instead of Diffview's
global previous-tab fallback, preventing a file from one worktree from opening
inside another worktree's workspace tab.

From inside Diffview, `<leader>gx` closes the current view. From its source
workspace it closes the most recently used Diffview child, one view per press.
Quitting the workspace's final window still closes all of its transient
children, while quitting one split when the parent has another window keeps
them open. Diffview children belonging to other workspace tabs are never
closed or reused.

## Change detection

A reviewed record contains a fingerprint of the actual Git endpoints for that
file, not only its path or the branch's commit SHA. The fingerprint includes
the entry kind/status, old and new paths, blob identities, and file mode.

Diffview's `files_updated` event revalidates records while a view is open, and
opening the comparison again revalidates persisted records. Consequently:

- A new/rebased commit that leaves the file's compared blobs unchanged keeps
  its reviewed mark.
- A commit, index update, or working-tree edit that changes the file's diff
  removes its reviewed mark.
- A newly changed file starts unreviewed.
- A file no longer present in the comparison is not counted in progress.
- A rename is a distinct review entry because its old and new paths form part
  of its identity.

This content-aware behavior avoids invalidating an entire review after an
unrelated commit while preventing a stale mark from hiding a changed diff.

## Storage and safety

Review records are stored outside the repository under:

```text
stdpath("state")/diffview-review/<review-id>.json
```

The directory is mode `0700` and state files are mode `0600`. Updates use a
per-review lock and atomic replacement so concurrent Neovim processes do not
silently overwrite each other. Git commands use argument arrays and run only
inside a trusted workspace.

Branch-review highlights use a separate extmark namespace and never change the
Gitsigns comparison base. Existing stage/reset hunk mappings therefore keep
their normal working-tree semantics during review. Binary, ignored, special,
and files over the configured 40,000-line Gitsigns limit are left undecorated.

The state deliberately contains repository/branch/comparison identifiers and
relative file paths, but no file contents or diff patches.
