# New project quick start

Open `:ProjectSetup` from any buffer, or choose **Project Setup** on the
dashboard. Jump directly with `:ProjectSetup db`, `:ProjectSetup task`,
`:ProjectSetup languages`, or `:ProjectSetup hurl`. Press `q` or `Esc` to close.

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
view running tasks and completed history. This config discovers VS Code tasks
and manual shell tasks; it does not list package scripts automatically. Tasks
run in the active workspace/worktree.

Starting a task automatically opens the task list and its output at the bottom,
while keeping focus in the editor. Subsequent runs reuse the dock and show the
new task. `<leader>to` remains available to hide or reopen it.

`<leader>ta` selects an individual run, including repeated tasks with the same
name. Each entry shows its task ID and status before opening its action menu.
`<leader>tx` clears all completed tasks in the list, preserving pending and
running tasks. It also removes their output buffers, so save any needed output
first.

Inside the task list, move with `j`/`k` (or `{`/`}` to jump between tasks),
press `<CR>` for the selected task's actions, `dd` to dispose that task, or
`X` to clear completed history. Disposing a running task also stops it.
Use `o` to open output, `p` for a preview, `?` for keymap help, and `q` to close
the list. Closing the list keeps the tasks and their history.

## Languages

Install a new language's registered servers and parsers with
`:PackLspInstall <language>`, for example `:PackLspInstall typescript` or
`:PackLspInstall golang`. Language names match files in `lua/languages/`.
Formatters come from the project or system `PATH`; see `docs/dependencies.md`
when formatting is unavailable.

## Python

Provision Python, Basedpyright, Ruff, pytest, and debugpy in your Nix devShell,
then open Neovim after direnv has loaded it. Inherited tools take precedence
over Mason. No uv is required.

Use `<leader>cv` / `:PythonEnvSelect` to select an existing venv, or
`:PythonEnvReset` to use the inherited environment. Choices are remembered per
workspace/worktree; `:PythonEnvInfo` shows the effective interpreter.

From a Python buffer, `<leader>tr` offers run-file and pytest tasks using that
interpreter. `<leader>db` sets a breakpoint and `<leader>dc` starts Python/DAP
or pytest debugging. Completion, linting, formatting, and navigation use the
existing editing keymaps. See [python.md](python.md) for tools, keymaps, and
environment behavior.

## Hurl

Install the Hurl CLI (`hurl`) and make sure it is available on `PATH`. Create
`.hurl` request files in your project. For example, `requests/users.hurl`:

```hurl
GET {{base_url}}/users
Authorization: Bearer {{token}}
```

Put shared values in `.env` and environment-specific overrides in files such as
`.env.local` and `.env.staging`:

```dotenv
base_url = http://localhost:3000
token = dev-token
```

Open a `.hurl` file and press `<leader>he` to choose an environment,
`<leader>hr` to run the request under the cursor, or `<leader>ha` to run all
requests in the file. `<leader>ht` runs in test mode and `<leader>ho` opens the
latest result. The active environment is shown in the statusline and remembered
per project folder. Environment files inherit `.env` values, with the selected
file taking precedence. Add files containing real credentials to `.gitignore`.

If workspace Safe Mode is enabled, trust the workspace before running requests.
See `:HurlEnv`, `:HurlRun`, `:HurlRunAll`, and `:HurlTest` for equivalent
commands.
