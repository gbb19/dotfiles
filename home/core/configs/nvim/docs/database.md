# Database workflow

The database tooling is a small Neovim-native client backed by the installed
`psql`, `mysql`, or `sqlite3` executable. Query, export, metadata, connection
test, and EXPLAIN operations all use the same bounded process runner. Results
remain process-local `nofile` buffers and are never written as result files.

## Connection profiles

Put a `.db` file inside the trusted workspace:

```text
development=postgresql://app@localhost/app_development
local_mysql=mysql://app@localhost:3306/app_development
local_sqlite=sqlite:///absolute/path/to/app.db
```

Automatic binding and profile selection search from the SQL file's directory
up to and including its workspace root. The nearest `.db` wins. Its resolved
path must belong to that workspace. PostgreSQL service URIs and
credentials supplied through the clients' standard configuration remain
supported.

In PostgreSQL, `<leader>ri` lists user tables and views exposed by the system
catalog even when the current role cannot select from them. Such entries show
`[no SELECT]`; their preview explains the restriction, and confirming one does
not run a query. SQL completion and connection-time metadata prefetch continue
to include only selectable relations. MySQL metadata visibility is controlled
by the server's privileges, so the picker cannot list objects the server hides.

To compare table schemas without writing SQL, open `<leader>ri`, mark two or
more tables with `<Tab>`, then press `<CR>`. The read-only pane places each
table's columns side by side in alphabetical order, with type and
nullability visible next to each field. Rows across tables stay independent.
Fields with the same name start paired, sharing a number and color. To pair
fields with different names, move to one field and press `m`, then choose
its counterpart; `u` undoes the last manual pair. Pairing changes only the
visual marks, not the alphabetical order. Press `q` to close the pane. Confirming a
single table keeps the existing sample-row inspection behavior.

An inline URI password is accepted only when `.db` has no group or world
permission bits. On macOS or Linux:

```sh
chmod 600 .db
```

Inline passwords are removed from process arguments. The client creates a
mode-`0600` credential file under Neovim's private process runtime directory,
passes only that file's path to the CLI, and removes it on completion, timeout,
or cancellation. Prefer `pg_service.conf`/`.pgpass` or MySQL option files when
credentials should not live in the repository at all.

## Resource limits

Defaults protect the Neovim process from an accidental query returning an
unbounded result:

- output: 8 MiB per database process;
- query/export/EXPLAIN: no timeout; they run until completion or cancellation;
- result history: 10 buffers per SQL source;
- on-demand metadata timeout/output: 10 seconds and 2 MiB;
- connection-time metadata prefetch timeout/output: 30 seconds and 8 MiB;
- connection test timeout: 5 seconds.

Query and EXPLAIN may run concurrently, with a default maximum of three
interactive database processes per SQL buffer and six across Neovim. Export is
limited to one per buffer so two out-of-order completions cannot overwrite the
clipboard unpredictably. Metadata concurrency is capped at four per buffer.

Each result-producing request reserves its sequence number when it starts.
History therefore follows launch order even when later queries finish first,
and a late older result cannot replace the newest requested result in the pane.
The result winbar shows both execution time and raw CLI output size, for example
`Exec: 0.125s | Output: 42.3 KiB`.

Override the user-facing limits before the database module loads:

```lua
vim.g.database_max_output_bytes = 16 * 1024 * 1024
vim.g.database_max_history = 20
vim.g.database_max_concurrent_per_buffer = 4
vim.g.database_max_concurrent = 8
```

`<leader>rk` cancels active query, export, and EXPLAIN processes for the SQL
buffer. Closing the source buffer or Neovim also terminates tracked processes.
Metadata and connection probes retain their short internal timeouts so
background completion and health checks cannot remain stuck indefinitely.

After a connection becomes active, the editor fetches its tables and columns
in one background process and warms the SQL completion caches. SQL completion
remains manual and opens with `<C-Space>`. Fidget reports metadata loading and
its ready, failed, timed-out, or cancelled result. Switching profiles
invalidates the previous prefetch and starts a new one for the selected
environment. PostgreSQL metadata discovery filters
TimescaleDB internal schemas, inherited chunk relations, and compressed or
columnstore backing relations before loading their columns.

Completion uses the statement at the cursor, including multiline statements
with blank lines or comments. Table names complete after `INSERT INTO`,
`UPDATE`, and `DELETE FROM`; columns complete in an INSERT column list,
`SET`, `WHERE`, and `RETURNING` without requiring an alias prefix. Qualified
aliases also work in `UPDATE ... FROM`, `DELETE ... USING`, and PostgreSQL
upserts with `excluded.`. A schema prefix such as `public.` in a table position
suggests tables rather than columns. Unqualified columns from joined tables
are merged; use an alias to narrow the suggestions to one table. This is a
lightweight context parser, so it does not infer the output columns of CTEs
or derived tables.

CSV and JSON clipboard export use the same escaped tabular stream on every
adapter. JSON cell values are therefore encoded as strings so identifiers such
as `001` are not silently coerced to numbers.
In a result buffer, `<leader>yc` yanks the current/selected rows as CSV and
`<leader>yj` yanks them as formatted JSON. JSON keys retain the query-column
order, and valid object/array values such as PostgreSQL `json`/`jsonb` cells are
embedded as nested JSON rather than escaped a second time.
`<Tab>` moves through column starts and has one additional stop at the right
edge of the row, allowing the complete final column to scroll into view;
`<S-Tab>` moves back to the final column start.

The output limit is applied while stdout/stderr are arriving, before the full
response is materialized. This matters because a result can otherwise exist
simultaneously as process output, split Lua strings, an original-lines cache,
and a Neovim buffer; retained history multiplies that memory cost.

## Safety boundaries

- Every execution path checks the profile, service, and URI for a production
  marker and requires typing `yes`.
- `EXPLAIN ANALYZE` accepts only conservatively classified read-oriented SQL;
  write/DDL keywords, including write CTEs, are rejected. PostgreSQL/MySQL run
  it in a read-only transaction that is rolled back, while SQLite enables
  `query_only` in the dedicated CLI process.
- SQL is sent over stdin using an argv array, not through a shell.
- Metadata identifiers are SQL-literal escaped and CSV/TSV output is parsed
  with quote/escape awareness.
- PostgreSQL starts with `-X`, so project/user `psqlrc` behavior cannot alter
  these non-interactive commands.

This is an application guardrail, not a database authorization boundary. Use a
read-only database role for production inspection and enforce statement/resource
limits on the database server as the final control.
