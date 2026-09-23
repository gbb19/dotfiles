# New project quick start

Open `:ProjectSetup` from any buffer, or choose **Project Setup** on the
dashboard. Jump directly with `:ProjectSetup db`, `:ProjectSetup http`,
`:ProjectSetup task`, or `:ProjectSetup languages`. Press `q` or `Esc` to close.

Trust a new workspace when prompted before using project tools. Check its
current state with `:WorkspaceStatus`. Project tools are disabled in Safe Mode.

## Database

Create `.db` in the project root, with one named connection per line:

```text
development=postgresql://app@localhost/app_development
local_sqlite=sqlite:///absolute/path/to/app.db
```

Replace the sample URIs with your own connections and install the matching CLI
(`psql`, `mysql`, or `sqlite3`). Prefer the CLI's credential store over putting
passwords in `.db`. If `.db` contains private details, add it to `.gitignore`.
Inline passwords require a private file (`chmod 600 .db` on Unix).

Open a `.sql` file, press `<leader>re` to select a connection, then
`<leader>rr` to run the SQL block under the cursor. Use `<leader>ri` to browse
tables and `<leader>rh` for result history. See `docs/database.md` for profile
details and production safeguards.

## HTTP and GraphQL

Create `http-client.env.json` in the project root:

```json
{
  "local": { "API_URL": "http://localhost:3000" }
}
```

Create `http/health.http`:

```http
### Health
GET {{API_URL}}/health HTTP/1.1
```

Open the `.http` file, press `<leader>ke` to select an environment, then
`<leader>kr` to send the request. Kulala may download its backend and parser on
first use. For secrets, create `http-client.private.env.json` with the same
environment names, add it to `.gitignore`, and reference variables such as
`{{API_TOKEN}}` in requests. Commit a redacted
`http-client.private.env.example.json` if teammates need a template.
For GraphQL, press `<leader>kg` in a request buffer to download its schema.
See `docs/kulala.md` for multiple services and detailed request examples.

## Tasks

Create `.vscode/tasks.json` in the project root:

```json
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "test",
      "type": "shell",
      "command": "npm test",
      "group": "test",
      "problemMatcher": []
    }
  ]
}
```

Replace `npm test` with this project's command, such as `go test ./...` or
`cargo test`. Press `<leader>tr` to choose and run a task, and `<leader>to` to
view running tasks. This config discovers VS Code tasks and manual shell tasks;
it does not list package scripts automatically. Tasks run in the active
workspace/worktree.

## Languages

Install a new language's registered servers and parsers with
`:PackLspInstall <language>`, for example `:PackLspInstall typescript` or
`:PackLspInstall golang`. Language names match files in `lua/languages/`.
Formatters come from the project or system `PATH`; see `docs/dependencies.md`
when formatting is unavailable.
