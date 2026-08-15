# Native Windows (x86_64)

This document describes the current state of this config when running native
`nvim.exe` on 64-bit Windows 10 or 11. WSL is a Linux environment and should
follow the normal Linux setup instead.

Native Windows support is usable, but it is not yet equivalent to macOS/Linux.
Plugin installation, LSP/DAP management, search, the external file opener, and
workspace-session storage have Windows-capable implementations. The remaining
platform-specific gaps are primarily full-suite test coverage, project-owned
task portability, and filesystem edge cases.

| Area | Current native Windows status |
|---|---|
| Core editing and `vim.pack` | Supported when Neovim and Git are on `PATH` |
| Mason LSP/DAP installation | Supported with a platform-aware Mason `bin` path |
| Treesitter | Supported with `tree-sitter`, `curl`, `tar`, and a C compiler |
| Search and file picker | Supported with native `rg.exe`; `fd.exe` is optional |
| External file/URL opener | Supported through Windows `rundll32` |
| Workspace session JSON | Supported with case-insensitive root identity and junction-safe validation |
| Terminal close/session guard | Supported through PowerShell/CIM with fail-closed errors |
| Git worktrees | Supported; Diffview merge resolution uses Git argv and Lua processing |
| Kulala | Supported on Windows x86_64 only |
| Automated tests | Focused native PowerShell suite; the complete suite remains POSIX-oriented |

## Config location

Neovim normally reads the config from `%LOCALAPPDATA%\nvim`. Confirm the actual
path on the machine from inside Neovim:

```vim
:lua print(vim.fn.stdpath("config"))
```

Either place this checkout at that path or create a directory junction from the
Neovim config path to an existing checkout. In PowerShell, with the target path
changed to match the local clone:

```powershell
$configPath = Join-Path $env:LOCALAPPDATA 'nvim'
New-Item -ItemType Junction -Path $configPath -Target 'C:\src\dotfiles\.config\nvim'
```

`New-Item` expects `$configPath` not to exist already. Back up or move an
existing config deliberately before creating the junction.

## Required software

Make the following commands available on `PATH` before starting Neovim:

- Neovim 0.12 or newer (`nvim.exe`).
- Git 2.31 or newer. It is used by `vim.pack`, Gitsigns, Diffview, and the
  worktree workflow.
- PowerShell (`pwsh.exe` or `powershell.exe`), `curl.exe`, and `tar.exe`.
- ripgrep (`rg.exe`) for file search, grep, and live grep.
- An archive extractor supported by Mason, such as 7-Zip.
- `tree-sitter` CLI 0.26.1 or newer and a C compiler (MSVC, clang, or gcc) for
  nvim-treesitter parser installation.

These are strongly recommended:

- fd (`fd.exe`) for faster file discovery. The file picker uses `rg.exe` when
  `fd.exe` is unavailable.
- A Nerd Font configured in the terminal for icons.
- Node.js and npm for the TypeScript/JavaScript language server, debug adapter,
  and npm-based formatters.

Optional feature-specific commands are described in
[dependencies.md](dependencies.md). Database workflows additionally need the
matching `psql.exe`, `mysql.exe`, or `sqlite3.exe`. Formatters are intentionally
resolved from the project or system `PATH`, not installed automatically by this
config.

Kulala's downloaded backend supports Windows x86_64, but not Windows ARM64.
This guide therefore targets x86_64 Windows only.

You can check the core commands from PowerShell with:

```powershell
Get-Command nvim, git, curl, tar, tree-sitter, rg
Get-Command fd
```

The second command reports an error when the optional `fd.exe` is absent; that
does not prevent the file picker from using `rg.exe`.

### File picker command failures

If `<leader>ff` reports a failed command resembling:

```text
find . -type f -not -path */.git/* -not -path */.*
```

then neither `fd.exe` nor `rg.exe` was visible to that Neovim process and
Snacks attempted to use Windows' unrelated `find.exe` as if it were POSIX
`find`. This config prevents that fallback on native Windows: it selects
`fd.exe` when available and otherwise selects `rg.exe`, producing a missing
`rg` error instead of running the incompatible command.

After installing ripgrep or changing `PATH`, close and reopen the terminal and
Neovim. Check what the new Neovim process can resolve with:

```vim
:echo executable('rg')
:echo executable('fd')
```

The first command must print `1`. The second may print either `0` or `1`.

## First start

Start Neovim from the project that should become the initial workspace:

```powershell
Set-Location C:\src\project
nvim
```

Review the workspace trust prompt before allowing project-local configuration
or project tooling. Then run these commands interactively:

```vim
:PackRevert
:PackLspInstall
:TSUpdate
:PackHealth
:checkhealth
```

`:PackRevert` aligns plugins with the committed lockfile. `:PackLspInstall`
without arguments installs all configured Mason LSP servers, DAP adapters, and
Treesitter parsers; language names may be passed to install a smaller set.

`codebook-lsp` is the exception: the config intentionally does not install it
through Mason. Put `codebook-lsp.exe` on `PATH` to enable spelling diagnostics,
or leave it absent and that feature will remain disabled.

For deeply nested repositories, Windows long-path support may also be needed.
Enable the operating-system policy first; the matching Git setting is:

```powershell
git config --global core.longpaths true
```

This is an optional user-wide Git change, not a command run by the config.

## Workspace sessions and restore on Windows

### State storage and root identity

Workspace sessions themselves do not use shell scripts. They are private,
atomic JSON snapshots stored below Neovim's state directory. Print the actual
state directory with:

```vim
:lua print(vim.fn.stdpath("state"))
```

The snapshots are under its `workspace-sessions` subdirectory. Each trusted,
canonical workspace root has an independent snapshot. Windows root identity is
case-insensitive and treats slash and backslash spellings consistently, so a
drive-letter case change does not invalidate the snapshot. The stored data
contains relative file paths, split layout, window views, active window,
tab-local working directory, and Bufferline pins. File contents and executable
Vim commands are not stored.

Saves write a temporary file and atomically replace the previous snapshot.
Unix `0700`/`0600` modes are requested where available; on Windows the state
directory remains protected by the user profile's ACLs instead.

### Save and restore behavior

Use these commands as on macOS/Linux:

```vim
:WorkspaceSessionSave
:WorkspaceSessionRestore
```

Session validation rejects path traversal, absolute and drive-relative paths,
rooted backslash paths, UNC paths embedded in relative fields, NTFS alternate
data streams, paths outside the trusted root, and symlink/junction escapes. A
snapshot is bound to its canonical workspace root, so it should be treated as
machine-local state rather than copied between a Linux/macOS checkout and a
Windows checkout.

### Terminal close and restore guard

The close/session guard intentionally fails closed. Before closing a workspace
tab or replacing its layout during session restore, it checks for modified
buffers, active terminal child processes, and running Overseer tasks.

On native Windows, terminal process inspection uses PowerShell and
`Get-CimInstance Win32_Process` to identify the terminal process and count its
direct children. An interactive `cmd.exe`, `powershell.exe`, or `pwsh.exe`
without children is treated as idle; a child process or a non-shell terminal
command blocks close and session restore.

Inspection remains fail-closed. If PowerShell/CIM is unavailable, times out, or
returns malformed data, ordinary close and session restore remain blocked. In
that case:

- Exit and close the workspace terminal before `:q` or
  `:WorkspaceSessionRestore`.
- Use `:q!` or `:qa!` only when intentionally bypassing the close guard. There
  is no bang override for `:WorkspaceSessionRestore`; close the terminal first.

The workspace terminal preserves Neovim's configured shell on native Windows.
It does not select a `zsh.exe` exposed by Git for Windows or MSYS. The existing
zsh preference remains unchanged on macOS and Linux.

## Remaining Windows-specific gaps

The following limitations still need broader platform work or native test
coverage:

- `tests/run.sh` and several fixtures assume a POSIX shell and Unix process/file
  semantics. `tests/run.ps1` exercises workspace session save/restore and
  junction containment, portable platform helpers, real Git merge resolution,
  LSP configuration, plugin entrypoints, and module graph on `nvim.exe`, but it
  is not yet equivalent to the complete POSIX suite.
- Project-owned Overseer commands and `.vscode/tasks.json` entries may themselves
  contain `sh`, forward-slash executable paths, or other Unix-specific commands.
  Give those tasks Windows-specific commands when required.
- Windows reserved file names, trailing dots/spaces, UNC database paths, and
  cross-volume junction edge cases do not have dedicated regression coverage.

For SQLite profiles, prefer forward slashes and the current URI form
`sqlite://C:/path/to/app.db`. PostgreSQL and MySQL URLs are not affected by drive
letters. See [database.md](database.md) for profile and credential handling.

## Verification checklist

After provisioning, verify at least the following in native `nvim.exe`:

1. `:checkhealth` reports Git, Mason, Treesitter, clipboard, and provider status.
2. `:PackHealth` reports the lockfile-managed plugin set correctly.
3. A file picker and live grep can find project files (`rg.exe`, optionally
   accelerated by `fd.exe`).
4. A configured LSP attaches and formatting resolves the expected executable.
5. `:WorkspaceSessionSave`, a normal restart, and
   `:WorkspaceSessionRestore` preserve the workspace layout.
6. An idle native shell allows normal workspace close, an active terminal child
   blocks it, and an inspection failure remains fail-closed.
7. `:GitWorktrees` can list worktrees and `:restart` can reopen a selected one.
8. Kulala and database commands are tested only if their optional dependencies
   are installed.

A minimal startup smoke test from PowerShell is:

```powershell
nvim --headless -n -i NONE "+lua print('startup-ok')" +qa
```

Run the focused native test suite from this config directory with:

```powershell
pwsh -NoProfile -File .\tests\run.ps1
```

`powershell.exe -NoProfile -File .\tests\run.ps1` may be used when PowerShell 7
is not installed.

The broader repository verification procedure remains documented in
[verification.md](verification.md), with the full-suite limitation above.
