# Engineering backlog

Audit snapshot: 2026-08-08

This backlog collects the actionable findings from the repository-wide review of
correctness, security, performance, portability, conventions, tests, and dead
code. Keep an item open until its acceptance criteria and verification steps are
complete.

Implementation note: all listed items are implemented and covered by
`tests/backlog_regressions.lua` plus the affected characterization suites. The
full repository suite passes outside the managed sandbox. In the managed macOS
sandbox, workspace trust/session artifact writes, terminal process inspection,
and Diffview's log-file write are denied by the sandbox rather than by these
changes.

Residual-risk hardening guarantees:

- Query, export, and EXPLAIN jobs remain busy until their `vim.system` exit
  callback untracks them. Cancellation sends SIGTERM and escalates to SIGKILL
  after one second if needed; a signal alone cannot unlock profile switching
  or disconnect. The switch callback also revalidates its source buffer,
  window, profile, and connection generation immediately before mutation.
- Successful Kulala schema downloads emit `User`/`KulalaGraphQLSchemaUpdated`
  with the updated host. GraphQL caches invalidate per endpoint, and normal
  completion/hover uses asynchronous endpoint loads plus a bounded two-second
  TTL fallback (capped at 60 seconds) when filesystem metadata is unchanged.
  Missing/error endpoint results are memoized for the same TTL window.

Residual limits: cancellation sends SIGTERM and escalates to SIGKILL after a
one-second grace period, but tracking remains until Neovim receives the exit
callback. Only an uninterruptible OS process or a platform failure to deliver
that callback could delay a profile change indefinitely. The GraphQL TTL bounds
detection latency rather than eliminating it, and external schema writers that
do not update Kulala's database or emit the User event are observed on the next
TTL refresh.

## Priority and status

- P0: data-loss, wrong-target, or wrong-database risk; fix first.
- P1: security, correctness, or portability issue with a narrower trigger.
- P2: performance hardening, convention cleanup, or low-risk maintenance.
- Confirmed: reproduced dynamically or demonstrated against the installed tool.
- Review: identified statically and needs a regression test as part of the fix.

## Summary

| ID | Priority | Evidence | Area | Status | Work item |
| --- | --- | --- | --- | --- | --- |
| CORE-001 | P0 | Confirmed | Files | Implemented | Make file rename transactional and preserve unsaved edits |
| DB-001 | P0 | Confirmed | Database | Implemented | Reject stale connection-test callbacks |
| CORE-002 | P0 | Confirmed | Lifecycle | Implemented | Prevent `UILeave` from discarding modified buffers |
| DB-002 | P1 | Confirmed | Database | Implemented | Keep the table picker bound to its source buffer and connection |
| DB-003 | P1 | Confirmed | Database | Implemented | Make table hover safe across async buffer/window changes |
| DB-004 | P1 | Confirmed | Security | Implemented | Detect inline passwords case-insensitively |
| KULALA-001 | P1 | Review | GraphQL | Implemented | Scope cached schemas to the active endpoint/project |
| PORT-001 | P1 | Confirmed | Portability | Implemented | Make idle-terminal detection portable and observable |
| DB-005 | P2 | Review | Database | Implemented | Reject stale metadata-completion responses |
| GQL-001 | P2 | Confirmed | GraphQL | Implemented | Replace broken and synchronous GraphQL search fallbacks |
| LSP-001 | P2 | Review | LSP | Implemented | Do not mutate shared client formatting capabilities per buffer |
| DB-006 | P2 | Review | Lifecycle | Implemented | Do not stop an unowned PostgreSQL LSP daemon at exit |
| PERF-001 | P2 | Confirmed | Performance | Implemented | Remove synchronous full-schema reads from completion/hover |
| CLEAN-001 | P2 | Confirmed | Cleanup | Implemented | Remove unused project helper exports |
| CLEAN-002 | P2 | Confirmed | Convention | Implemented | Reduce use of the `core.utils` compatibility facade |

## P0 — fix first

### CORE-001 — Transactional file rename

Locations: `lua/core/files.lua`, `lua/plugins/lsp/servers/vtsls.lua`

The current flow renames the disk file, clears the buffer's modified flag, and
runs `edit!`. Unsaved buffer contents are therefore lost. If setting the new
buffer name fails after `eventignore=all`, the global option is not restored and
the disk file has already moved.

Acceptance criteria:

- Preserve the exact current buffer contents and modified state when renaming.
- Validate target-path and buffer-name conflicts before moving the disk file.
- Restore `eventignore` on every success and failure path (use protected cleanup).
- Roll back the disk rename if a later Neovim operation fails, or fail before any
  irreversible step.
- Do not use `edit!` to finish an in-memory rename.
- A named buffer with no existing disk entry is renamed in memory only; callers
  must explicitly write it after the transaction if they want to create a file.
- Add regression tests for a modified buffer, an existing target file, an
  already-loaded target buffer, an injected post-rename failure, and the vtsls
  modified-TypeScript file-rename path.

Verification:

- The new path owns the unsaved text after rename and the buffer remains
  modified until explicitly written.
- The old path and global options remain unchanged after every rejected rename.
- vtsls uses the same transaction and never force-deletes the modified source
  buffer.

### DB-001 — Connection request generations

Location: `lua/plugins/database/db.lua`

Killing connection test A before starting B does not prevent A's eventual
callback from mutating `b:db` and `b:db_connection_status`. A late success can
replace B with the wrong database, and a late failure can clear a successful B.

Acceptance criteria:

- Assign a monotonically increasing connection generation or request token per
  buffer.
- Let a callback mutate buffer state, statusline state, notifications, or LSP
  state only when its token is still current.
- Treat cancelled connection probes as neutral; they must not set `failed`.
- Invalidate the token on buffer deletion and explicit disconnect/switch.
- Add deterministic out-of-order tests for A-success-after-B, A-failure-after-B,
  cancellation, and buffer deletion.

Verification:

- In every callback order, the last requested profile is the only profile that
  can become active.

### CORE-002 — Modified-buffer-safe last-UI handling

Location: `lua/core/autocmds.lua`

After the final UI disconnects, the scheduled `qa!` bypasses the normal modified
buffer guard. A terminal/tmux disconnect can therefore discard unsaved work.

Acceptance criteria:

- Never force-quit while a listed or relevant hidden buffer is modified.
- Preserve the intended orphan-server cleanup after a grace/reconnect window.
- Define behavior for multiple UIs, transient reconnects, terminal buffers, and
  an already-running exit.
- Prefer the existing trusted workspace session policy when an automatic clean
  shutdown is safe; never silently serialize unsaved contents as a substitute.
- Add headless event-level tests for clean, modified, reconnecting, and multi-UI
  states.

Verification:

- Final-UI loss cannot destroy unsaved text, while a clean orphaned embedded
  server still terminates predictably.

## P1 — correctness, security, and portability

### DB-002 — Source-bound table picker

Location: `lua/plugins/database/picker.lua`

The picker captures a source buffer and database URL but does not validate them
when table discovery completes or an item is confirmed. If the source buffer is
deleted, insert mode writes the table name into whichever buffer is current. In
view-only mode, a picker opened for an old profile can still query that old
connection after the visible buffer has switched profiles.

Acceptance criteria:

- Capture source buffer, source window, connection identity, and connection
  generation when opening the picker.
- Abort discovery, preview, insert, and inspect callbacks when the source is
  invalid or its active connection no longer matches.
- Insert through a buffer-specific API at a captured/extmark position; never use
  `nvim_put` against an implicit current buffer.
- Re-run production classification against the captured connection identity.
- Add tests for closed source, hidden source, switched window, switched profile,
  and out-of-order metadata callbacks.

Verification:

- Confirming a stale picker never edits another buffer or queries an obsolete
  connection.

### DB-003 — Async-safe table hover

Location: `lua/plugins/database/hover.lua`

The metadata callback uses the current window/cursor and then writes buffer-local
state for the original buffer without validating it. Closing the source while
metadata is pending raises `Invalid buffer id`; moving elsewhere can anchor the
float to an unrelated cursor.

Acceptance criteria:

- Capture and validate the source buffer, window, cursor context, table name,
  and connection generation before rendering.
- Cancel or ignore the response after buffer deletion, window closure, cursor
  context change, profile switch, or a newer hover request.
- Close and delete any temporary float/augroup created by an invalidated request.
- Add regression tests for all invalidation paths and out-of-order responses.

Verification:

- No delayed hover callback throws or opens UI in an unrelated window.

### DB-004 — Case-insensitive inline-password policy

Location: `lua/plugins/database/db.lua`

The private-file permission check looks only at `parsed.query.password`. URI
query keys preserve their original case, so a profile containing
`?PASSWORD=secret` bypasses the mode check even though password redaction finds
the value case-insensitively.

Acceptance criteria:

- Normalize URI query keys for security decisions, or use the same canonical
  password detector as redaction.
- Cover `password`, `PASSWORD`, mixed case, percent-encoding, authority
  passwords, duplicate keys, and password-free profiles.
- Continue requiring no group/world permission bits whenever any inline secret
  is present.

Verification:

- Every supported spelling of an inline password is rejected from an insecure
  `.db` file and accepted from a private file.

### KULALA-001 — Endpoint-scoped GraphQL schema cache

Location: `lua/plugins/kulala/graphql.lua`

The cache selects `schema_json` from every row in `graphql_schemas` and merges all
types into one name-keyed map. Same-named types from different hosts overwrite
one another in database row order, so completion and hover can describe the
wrong project's schema.

Acceptance criteria:

- Resolve the active request endpoint/project before selecting a schema.
- Query by the table's endpoint key (`host`) instead of merging every row.
- Key in-memory caches by endpoint plus schema revision.
- Define a safe no-match fallback that does not leak another endpoint's schema.
- Add two-host fixtures with conflicting type names and test both directions.

Verification:

- Completion and documentation use only the schema associated with the active
  request endpoint.

### PORT-001 — Portable terminal activity detection

Locations: `lua/core/workspace_tab_close.lua`, `docs/dependencies.md`

Workspace close synchronously invokes `ps` and `pgrep`, neither of which is
documented. Missing or restricted process inspection treats an idle shell as
active and blocks safe tab closure. The shell-name allowlist is also incomplete
for platform-specific executable names.

Acceptance criteria:

- Prefer Neovim/job metadata or a platform adapter; isolate unavoidable process
  inspection behind a capability check.
- Avoid blocking waits on the UI path where possible.
- Distinguish "active child", "idle shell", and "inspection unavailable" so the
  user receives an actionable reason rather than a false active-job claim.
- Handle supported macOS/Linux shell names and Windows suffixes, or explicitly
  document the supported platforms.
- Document required optional tools and add tests for missing, denied, idle, and
  active-child cases.

Verification:

- An idle terminal can be closed on supported platforms, and unavailable
  inspection degrades with a clear, intentional policy.

## P2 — hardening and maintenance

### DB-005 — Stale metadata completion responses

Locations: `lua/plugins/database/columns.lua`, `lua/plugins/database/tables.lua`

Completion callbacks cache by captured URL but do not verify that the source
buffer and completion session still belong to that URL when the response
arrives. Blink may discard some old sessions, but the source should enforce its
own buffer/connection ownership.

Acceptance criteria:

- Validate buffer, connection generation, and request generation before caching
  or invoking the completion callback.
- Ensure an older request cannot replace a newer request for the same source.
- Add switched-profile, deleted-buffer, and out-of-order response tests.

### GQL-001 — GraphQL navigation fallback cleanup

Location: `ftplugin/graphql.lua`

The fallback passes GNU grep's `--include` to the configured `rg --vimgrep`; the
installed ripgrep rejects that flag. Hover also builds a shell command string and
runs `systemlist` synchronously, blocking the UI and making path/result parsing
fragile (notably filenames containing `:`).

Acceptance criteria:

- Prefer one shared argv-based asynchronous search implementation.
- Use ripgrep-native globs (`-g`) when ripgrep is selected.
- Parse structured/vimgrep output without splitting a full path naively on `:`.
- Escape the symbol as regex data or use a literal-safe construction.
- Fall back to LSP/quickfix cleanly when the search tool is unavailable.
- Add tests for spaces/colons in paths, regex characters in symbols, missing
  Snacks/ripgrep, and no matches.

### LSP-001 — Buffer-local formatting arbitration

Location: `lua/plugins/lsp/attach.lua`

When Conform has a formatter for one buffer, the code disables formatting on
the shared LSP client's global `server_capabilities`. Other buffers attached to
the same client can then lose LSP fallback even when Conform is unavailable for
them.

Acceptance criteria:

- Leave advertised client capabilities immutable after initialization.
- Choose Conform versus LSP at format invocation time using the target buffer.
- Test one shared client attached to buffers with and without an available
  Conform formatter.

### DB-006 — PostgreSQL LSP daemon ownership

Location: `lua/plugins/database/db.lua`

Every Neovim exit synchronously runs `postgres-language-server stop` with a
one-second wait. If the daemon is shared, one instance can stop another
instance's service; the wait also delays shutdown. Ownership semantics still
need an integration test.

Acceptance criteria:

- Confirm the server's actual daemon lifecycle and multi-instance behavior.
- Stop only a process started and owned by this Neovim instance, if stopping is
  necessary at all.
- Avoid a synchronous global stop on `VimLeavePre`.
- Add a two-instance or process-ownership integration test.

### PERF-001 — Non-blocking, precise GraphQL schema cache

Location: `lua/plugins/kulala/graphql.lua`

The first completion/hover runs synchronous `sqlite3` and decodes all stored
schemas on the UI thread. Cache invalidation compares only second-resolution
mtime, which can miss multiple updates within one second.

Acceptance criteria:

- Fetch only the active endpoint schema asynchronously or preload it off the
  completion path.
- Coalesce concurrent loads and ignore stale responses.
- Use an endpoint revision such as `updated_at`, a higher-resolution stat, or a
  content/version key rather than `mtime.sec` alone.
- Keep the last valid endpoint-scoped cache available during refresh.
- Normal completion/hover callers re-check the database stat before using an
  existing cache; missing endpoint rows are memoized until the database changes.
- Invalidate an owned endpoint immediately after a successful Kulala schema
  download and use a bounded asynchronous TTL fallback for same-metadata
  updates; memoize missing and error states so repeated callers do not hammer
  sqlite.
- Benchmark a cold completion against a multi-schema fixture and add cache
  invalidation tests for two writes in the same second.

### CLEAN-001 — Unused project helpers

Location: `lua/core/project.lua`

`get_linters` and `should_enable_lsp` are exported but have no repository
callers.

Acceptance criteria:

- Confirm they are not a documented external API.
- Delete them and their obsolete tests/docs, or add the intended caller if they
  represent missing behavior.
- Run the full module-graph and project-config suites after removal.

### CLEAN-002 — Compatibility-facade migration

Location: `lua/core/utils.lua` and current `require("core.utils")` callers

The compatibility facade is still referenced by 24 Lua files, despite the
module-boundary convention favoring focused modules. This is maintenance debt,
not a request for a single large rewrite.

Acceptance criteria:

- Migrate touched code incrementally to focused modules such as `core.notify`,
  path helpers, or the actual owning module.
- Do not duplicate helpers merely to remove an import.
- Remove facade exports only after repository-wide caller search and tests show
  they are unused.
- Keep this item open until no production caller requires the compatibility
  facade, or document the small stable API that intentionally remains.

## Completed during the audit

### KULALA-TEST-001 — Hermetic GraphQL schema fixture

Status: done

`tests/kulala_graphql.lua` now creates and uses a temporary SQLite schema fixture
instead of depending on the user's live Kulala database. The temporary data
directory is restored and removed after the test. The fixture suite covers
endpoint isolation, same-second cache refresh, and completion context with 70
GraphQL assertions.

## Verified with no backlog action

- The full test suite and `git diff --check` pass after the Kulala fixture fix.
- Headless startup succeeds.
- Installed plugin revisions match `nvim-pack-lock.json` exactly.
- Sequential warm startup measurements are better than the documented baseline;
  no startup regression was found.
- Workspace trust, session traversal/symlink guards, argv-based database
  execution, private temporary credential files, output limits, and result
  ownership already provide strong security and safety foundations.
