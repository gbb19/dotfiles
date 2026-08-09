# Verification

This is a reproducible checklist, not a permanent claim that later commits are
already verified.

## Required checks

Run from the Neovim config directory:

```sh
./tests/run.sh
git diff --check
nvim --headless -n -i NONE '+lua print("startup-ok")' +qa
```

The suite currently covers:

- `tests/backlog_regressions.lua` covers transactional file rename rollback,
  connection generations, source-bound database metadata, case-insensitive
  credential policy, delayed query/export/EXPLAIN execution boundaries,
  process-exit job tracking, graceful cancellation, bounded SIGKILL
  escalation, and profile/disconnect guards across active and
  cancellation-draining states, endpoint identity, terminal inspection
  states, GraphQL argv parsing and cache refresh/event invalidation/TTL
  memoization, buffer-local formatting arbitration, vtsls modified-buffer
  rename, picker insertion/toggle behavior, and removed project helper exports.

- Core commands, keymaps, autocmd groups, and Snacks configuration.
- Project-config trust classification, early loading of hash-matched content,
  isolated popup review without file-read/filetype autocmds or modelines,
  exact-buffer trust, persistent deny, and changed-file race rejection.
- Portable worktree context, primary/current detection, subproject cwd
  preservation, local exclude policy, selectable new-branch bases, async
  dirty/ahead/behind status, fetch, dry-run-first metadata prune with branch
  preservation, create/remove guards, one-shot target-session handoff, and
  native restart availability, trusted tab-local `tcd` workspaces, tab reuse,
  process-global cwd preservation, mixed-workspace restart guards, workspace-
  scoped Bufferline visibility, picker-resume isolation, and per-root declarative
  sessions shared by primary and worktree tabs. Session coverage includes private atomic JSON, relative paths,
  nested split/view/cwd restoration into only the current tab, empty-tab
  snapshot preservation, modified-buffer refusal, root mismatch, traversal,
  and symlink-escape rejection. Transient Diffview coverage verifies inherited
  root/cwd/parent context, workspace-only Bufferline indicators and tab
  navigation, session exclusion, real view lifecycle, and per-root view reuse.
  The Git branch
  picker is also covered for attached-only clean/dirty badges, existing divergence, async refresh,
  validated local/remote-base creation with dirty guards, rename guards, and
  merged-only local deletion. Branch/worktree actions use Ctrl-only contracts,
  including the worktree-tab `<C-t>` action, with grouped worktree add and
  maintenance menus and no custom Meta mappings.
  Both pickers lead with full branch labels; the worktree picker also avoids
  a duplicate primary label, and full details remain in search/preview.
  Gitsigns current-line blame is also covered for the transient missing-path
  state caused by a checkout, while unrelated blame failures remain visible.
- Static and live Snacks resume-state behavior plus clear-search arguments.
- Persistent Diffview review state, private atomic storage, restart recovery,
  content-aware invalidation after relevant commits, preservation across
  unrelated commits, new/removed diff-file progress, and unreviewed/resume
  keymap contracts.
- Database tooling's in-memory `nofile` result ownership/history, source-pane
  restoration, launch-ordered concurrent results, bounded history/process
  output/timeouts/concurrency, user-priority single-flight table pickers with
  Fidget progress, debounced latest-only column previews, and distinct
  busy/error/empty outcomes, private
  credential-file cleanup, argv redaction, production and read-only EXPLAIN
  guards, URI and quoted CSV/TSV parsing, dependency cycles, SQL parsing/export
  behavior, normal and visual execution mappings, immediate SQL-buffer loading,
  and buffer-local keymap contracts including `<leader>re` environment
  switching, `<leader>rk` cancellation, and `<leader>bd` result deletion.
- Native LSP configuration, Mason server-name validity, SQL completion context,
  cross-buffer completion-cache isolation, and workspace/filetype-scoped
  buffer-word completion.
- Orgmode loader idempotency and cached-call authorization, workspace-safe
  entrypoint mappings, stable notes-root and tab lifecycles, clipboard export
  scopes, and Org completion configuration.
- Kulala options, HTTP-buffer keymaps, public/private environment inheritance,
  nearest-subdirectory overrides, real `.http` file detection,
  `kulala-core-lsp` attachment, per-source result history, active-pane
  synchronization, async HTTP/GraphQL completion that reopens only for late
  Kulala results and safely ignores edit application after a source buffer is
  deleted, terminal-safe buffer-local manual completion, proactive
  result-to-editor navigation routing, API fallback
  protection, no-result pane removal, single-result-pane restoration across
  `A → B(no result) → A`, filetype-first navigation routing when `winfixbuf` is
  transiently unset, exact source-editor reuse when that pane is accidentally
  fixed, restored-pane lock/ownership protection, cycle popup, schema explorer,
  nested GraphQL selection completion correction, safe completion-backed field
  documentation, bounded resolved-request inspect lifecycle,
  repo-local named-example persistence, delayed queue-to-context binding, header
  exclusion, JSON/text replacement, overwrite cancellation, read-only full
  viewing, and concurrent example ownership,
  concurrent Fidget handles, progress-timeout/late-response ownership,
  out-of-order completion matching, cross-buffer request-source ownership,
  inactive-source upstream UI suppression, project-root environment isolation,
  nested-buffer selection sharing, source-buffer activation, immediate inlay
  hints with post-environment refresh, and
  active-environment lualine rendering with stale-selection validation and
  non-production-first fallback. A loopback mock HTTP server also forces B to
  complete before A and checks that environment headers, payloads, and source
  ownership remain isolated.
- Plugin entrypoints and the full Lua module graph.

The tests use the plugins installed in Neovim's data directory. They are useful
integration and characterization tests, but are not hermetic: they do not prove
that a fresh machine can download every dependency, that an LSP attaches to a
real project, or that every interactive picker/session/DAP workflow works.
The suite sends requests only to a deterministic `127.0.0.1` mock server; a
sandbox may therefore need loopback-bind permission. It does not prove that a
remote GraphQL server allows schema introspection or that its authentication is
valid; verify those interactively with `docs/kulala.md`.

## Performance

Use `nvim --startuptime` and compare against a recorded baseline on the same
machine. The dashboard timer is informational and is not a stable pass/fail
benchmark.

On 2026-07-26 with Neovim 0.12.4, three warm headless runs measured:

- Empty startup: 31.7–32.7 ms.
- Opening `init.lua`: 108.3–109.7 ms.

Investigate meaningful regressions against this baseline. Do not treat a fixed
100 ms threshold across different machines as correctness.

The Kulala loader added on the same date is registered at startup but does not
add the plugin package until an HTTP path or scratchpad is used. Its module
load measured about 0.12 ms in `--startuptime`; paired runs with a no-op loader
overlapped within normal run-to-run variance. Re-run the full baseline rather
than attributing machine-wide timing drift to that isolated number.

The lualine environment wrapper preserves that lazy-loading boundary;
characterization verifies that neither Kulala module is loaded during normal
startup.

## Health checks

Run `:checkhealth` interactively after the file-triggered plugins have loaded.
Headless checks can legitimately report inactive lazy-loaded plugins, missing UI
adapters, clipboard/tmux limitations, sandbox write failures, and missing
optional image/PDF/LaTeX/Mermaid tools. Record and fix core failures separately
from optional-feature warnings.
