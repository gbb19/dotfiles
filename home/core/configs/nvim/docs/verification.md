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

On native Windows, run the focused cross-platform suite and smoke test from
PowerShell:

```powershell
pwsh -NoProfile -File .\tests\run.ps1
git diff --check
nvim --headless -n -i NONE "+lua print('startup-ok')" +qa
```

The PowerShell runner covers workspace session save/restore and junction
containment, Windows-specific finder selection, Mason `PATH` composition,
terminal shell/CIM inspection, shell-free Git merge resolution, LSP
configuration, plugin entrypoints, and module cycles. It does not yet run every
POSIX-oriented fixture from `tests/run.sh`.

The suite currently covers:

- `tests/theme.lua` covers included dark/light variants, generic palette
  roundtrips, shared UI and native ColorScheme refresh, lazy consumers, real
  Snacks theme preview/confirm/cancel, stale callbacks, atomic persistence,
  invalid state and restart recovery. Both runners isolate theme preferences
  so tests neither use nor overwrite the user's saved choice.

- `tests/backlog_regressions.lua` covers transactional file rename rollback,
  connection generations, source-bound database metadata, case-insensitive
  credential policy, delayed query/export/EXPLAIN execution boundaries,
  process-exit job tracking, graceful cancellation, bounded SIGKILL
  escalation, and profile/disconnect guards across active and
  cancellation-draining states, endpoint identity, terminal inspection
  states, GraphQL argv parsing and cache refresh/event invalidation/TTL
  memoization, buffer-local formatting arbitration, native TypeScript
  modified-buffer rename, picker insertion/toggle behavior, and removed
  project helper exports.

- Core commands, keymaps, autocmd groups, Snacks configuration, split-local
  alternate-buffer history, fresh split seeding, and rejection of
  deleted/unlisted alternate-buffer history.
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
  snapshot preservation, modified-buffer refusal, branch-drift partial restore
  with missing-leaf collapse and cwd fallback, all-missing safe no-op, root
  mismatch, traversal, and symlink-escape rejection. Transient Diffview coverage verifies inherited
  root/cwd/parent context, workspace-only Bufferline indicators and tab
  navigation, session exclusion, real view lifecycle, per-action view slots,
  transactional same-slot replacement, cross-worktree async cancellation and
  `gf` parent targeting, most-recent child closing, and
  parent/root isolation.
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
- Kulala options, HTTP-buffer keymaps, upstream adapter compatibility,
  public/private environment inheritance, nearest-subdirectory overrides,
  per-source result history, active-pane synchronization, proactive
  result-to-editor navigation, API fallback protection, result-pane lifecycle,
  schema explorer behavior, bounded resolved-request inspection, repo-local
  named examples, concurrent request ownership and progress handles,
  active-environment statusline rendering, and formatting arbitration. A
  loopback mock HTTP server also verifies out-of-order completion and request
  ownership isolation.
- Plugin entrypoints and the full Lua module graph.

The tests use the plugins installed in Neovim's data directory. They are useful
integration and characterization tests, but are not hermetic: they do not prove
that a fresh machine can download every dependency, that an LSP attaches to a
real project, or that every interactive picker/session/DAP workflow works.
The suite sends requests only to a deterministic `127.0.0.1` mock server; a
sandbox may therefore need loopback-bind permission. It does not prove that a
remote GraphQL server allows schema introspection or that its authentication is
valid; verify those interactively with `docs/kulala.md`.

## Python integration

`tests/python.lua` runs in the normal suite. It creates real virtual
environments without pip and checks selection, persistence, workspace
isolation, native LSP settings ownership, DAP configuration, task execution,
missing tools, and inherited-PATH precedence.

The optional `tests/python_integration.lua` requires a Nix/direnv shell with
Python (including pytest and debugpy), Basedpyright, and Ruff. Run it from the
config directory using a disposable workspace:

```sh
python_config="$PWD"
python_workspace=$(mktemp -d)
(
  cd "$python_workspace"
  NVIM_PYTHON_INTEGRATION_ROOT="$python_workspace" \
  NVIM_PYTHON_CONFIG="$python_config" \
  nvim --headless -n -i NONE \
    --cmd 'let g:workspace_security_test_trusted = v:true | let g:workspace_session_test_directory = tempname() | let g:theme_test_state_path = tempname() | let g:python_env_test_state_directory = tempname()' \
    '+lua local ok, err = pcall(dofile, vim.env.NVIM_PYTHON_CONFIG .. "/tests/python_integration.lua"); if not ok then io.stderr:write(tostring(err) .. "\n"); vim.cmd("cquit 1") end' \
    +qa
)
```

This writes test files into the temporary workspace and checks real LSP
attachment, type diagnostics, import resolution, completion, Ruff formatting,
pytest through Overseer, environment switching with an attached LSP, a debugpy
breakpoint using the selected venv, and pytest debugging after reset. Debugpy
requires permission to bind a local socket.

On 2026-10-15, Neovim 0.12.6 passed all normal-suite tests, the 65 Python
workflow assertions, and all 20 real-tool assertions using Nix-provided
Python 3.14.7, Basedpyright 1.39.8, Ruff 0.16.10, pytest 9.1.1, and debugpy
1.8.22. A startup smoke check also verified that the environment module remains
lazy while its commands are registered.

Interactive `:checkhealth vim.lsp mason conform dap` in that Nix shell reported
Ruff ready and both Python LSPs attached with the expected interpreter. It had
no error entries; warnings included unavailable Black, pip, other language
toolchains, and mixed LSP position encodings. The real debugpy smoke test
validates the function-based adapter, which DAP's health checker cannot inspect.

Three alternating startup pairs measured 40.4–42.0 ms with Python command
registration disabled and 40.8–48.5 ms enabled. The command module itself took
0.039 ms; variation overlapped and the slowest pair was the first. These are
informational measurements on this machine, not a fixed performance threshold.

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

## Configuration review follow-up (2026-09-13)

The follow-up adds regression coverage for Oxfmt-only configuration detection,
independent JS/JSX/TS/TSX formatter overrides (including unnamed buffers),
TypeScript ESLint config discovery, and buffer/global format-on-save controls.
The controls preserve workspace restrictions and the existing save timeout.

The Diffview test now holds the rename-discovery callback while toggling review
highlights, then checks that renamed files use the correct base after release.
The original intermittent workspace-session terminal failure did not reproduce
in three focused repetitions; its assertion now includes job and ownership
diagnostics. No production terminal guard was weakened or changed.

An interactive `:checkhealth vim.lsp mason conform` on Neovim 0.12.5 reported
no errors. LuaLS and Codebook attached to `init.lua`. StyLua, Ruff formatting,
SQL formatting, and the HTTP formatter were available. From this checkout,
Conform reported missing `black`, `gofumpt`, `prettier`, `prettierd`, and
`rustfmt`; project-local tools may be available in their own projects. Mason
also reported unavailable optional ecosystem tools. No dependencies were
installed or updated as part of this change.

Three warm empty headless starts on this machine measured 39.06–39.71 ms before
and 39.72–41.14 ms after the change. Loading `core.autoformat` took
0.135–0.140 ms. These measurements were collected while other review work was
running and are informational, not a stable performance threshold. The startup
smoke check also verified registration of both format-toggle commands.
