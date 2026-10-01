# HTTP & GraphQL Workflow Architecture: Kulala Reference & Hurl Migration Guide

This document captures the complete architecture, behavioral specifications, data structures, and integrations of the custom HTTP/GraphQL workflow built around `kulala.nvim` in this Neovim configuration. Use this as an authoritative reference when designing and implementing the new **Hurl** (`.hurl`) workflow.

---

## Table of Contents

1. [Architectural Overview & Mental Model](#1-architectural-overview--mental-model)
2. [Module Breakdown & Feature Specifications](#2-module-breakdown--feature-specifications)
   - [2.1 Buffer Management & Keymaps (`buffers.lua`)](#21-buffer-management--keymaps-bufferslua)
   - [2.2 Response Results & History (`results.lua`)](#22-response-results--history-resultslua)
   - [2.3 Environment Coordinator & Persistence (`environment.lua`)](#23-environment-coordinator--persistence-environmentlua)
   - [2.4 Request Inspection Preview (`inspect.lua`)](#24-request-inspection-preview-inspectlua)
   - [2.5 Persistent Response Examples & Mocking (`examples.lua`)](#25-persistent-response-examples--mocking-exampleslua)
   - [2.6 GraphQL Engine & Schema Explorer (`graphql.lua`, `schema.lua`)](#26-graphql-engine--schema-explorer-graphqllua-schemaslua)
   - [2.7 Request Lifecycle & Progress Notifications (`progress.lua`, `upstream.lua`)](#27-request-lifecycle--progress-notifications-progresslua-upstreamlua)
   - [2.8 HTTP Document Formatter (`formatter.lua`)](#28-http-document-formatter-formatterlua)
3. [Full Keymap & Interaction Matrix](#3-full-keymap--interaction-matrix)
4. [External Plugin Integrations](#4-external-plugin-integrations)
5. [Hurl Migration Blueprint](#5-hurl-migration-blueprint)
   - [5.1 Format Comparison: `.http` vs `.hurl`](#51-format-comparison-http-vs-hurl)
   - [5.2 Feature Parity & Translation Matrix](#52-feature-parity--translation-matrix)
   - [5.3 Recommended Architecture for Hurl in Neovim](#53-recommended-architecture-for-hurl-in-neovim)
6. [Decommissioning & Cleanup Checklist](#6-decommissioning--cleanup-checklist)

---

## 1. Architectural Overview & Mental Model

The existing workflow treats `.http` / `.rest` documents as interactive API workbooks while maintaining strict window and buffer safety boundaries:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                                   Neovim Workspace                                     │
│                                                                                        │
│  ┌───────────────────────────────┐            ┌─────────────────────────────────────┐  │
│  │ Source Buffer (*.http)        │            │ Result Split (kulala-result://...)  │  │
│  │                               │            │                                     │  │
│  │ ### Request 1                 │  <leader>kr│ Status: 200 OK (124ms)              │  │
│  │ GET {{API_URL}}/users         │ ──────────>│ View: [B]ody [H]eaders [A]ll [S]tats │  │
│  │                               │            │ History: [b / ]b ([001] -> [002])   │  │
│  │ ### Request 2                 │            │ Lock: winfixbuf enforced            │  │
│  │ POST {{GRAPHQL_URL}}          │            └─────────────────────────────────────┘  │
│  └──────────────┬────────────────┘                               ▲                     │
│                 │                                                │                     │
│                 ▼                                                │                     │
│  ┌───────────────────────────────┐            ┌──────────────────┴──────────────────┐  │
│  │ Environment Coordinator       │            │ Fidget Progress & Async Collector   │  │
│  │ - Walks upward for env files  │            │ - Unique context ID per dispatch    │  │
│  │ - http-client.env.json        │            │ - Intercepts cancellation races     │  │
│  │ - Persists selection per-root │            │ - Maps response back to source buf  │  │
│  └───────────────────────────────┘            └─────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

### Core Design Principles:
1. **Source Buffer Ownership**:
   - Each HTTP request dispatch captures the active buffer ID and normalized file path at call time. Responses never pollute a different buffer even if the user switches active tabs while an asynchronous request is in flight.
2. **Dedicated, Locked Result Pane**:
   - Response results are routed into an unlisted `nofile` buffer named `kulala-result://<source-slug>/<counter>-<title>`.
   - The result window enables `winfixbuf` so standard buffer navigation (`:bnext`, `:buffer`, Snacks picker) never accidentally replaces the response view.
3. **Multi-Project Environment Isolation**:
   - Environments are scoped to project/service roots (`vim.g.KulalaProjectEnvironments`), allowing distinct subprojects (e.g. `services/auth` on `dev` and `services/billing` on `local`) to preserve independent active environments simultaneously.
4. **Safety Against Upstream Race Conditions**:
   - Specialized guards ([upstream.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/upstream.lua)) filter out invalid process cancellations, late JSON callbacks, and invalid buffer IDs when subprocesses terminate abruptly.

---

## 2. Module Breakdown & Feature Specifications

### 2.1 Buffer Management & Keymaps (`buffers.lua`)
* **File**: [lua/plugins/kulala/buffers.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/buffers.lua)
* **Responsibilities**:
  - Sets up buffer-local keymaps for `http` and `rest` filetypes.
  - Ensures treesitter parser is started asynchronously.
  - Binds `<C-Space>` / `<C-@>` in Insert mode to show contextual completion (routing to either Blink LSP or custom GraphQL schema completion).
  - Implements GraphQL schema downloading with automatic endpoint discovery from headers, environment variables, or buffer contents.

### 2.2 Response Results & History (`results.lua`)
* **File**: [lua/plugins/kulala/results.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/results.lua)
* **Responsibilities**:
  - Maintains an in-memory stack of responses per source document (`KulalaResultOwner`).
  - Creates unlisted scratch buffers for each result with filetype `kulala_result`.
  - **Dynamic View Renders**:
    - `B`: Body only (with JSON/Markdown syntax formatting).
    - `H`: Response Headers only.
    - `A`: Combined Headers and Body.
    - `O`: Script execution outputs / assertions.
    - `S`: Request timings, size, and HTTP status stats.
  - **History Cycling**:
    - `[b` / `]b`: Steps backward and forward through prior responses for that source buffer, displaying a floating status badge.
    - `<leader>kh`: Opens a fuzzy picker to select any past response by name/timestamp.
    - `<CR>`: Jumps from the response window directly back to the triggering line in the `.http` buffer.

### 2.3 Environment Coordinator & Persistence (`environment.lua`)
* **File**: [lua/plugins/kulala/environment.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/environment.lua)
* **Responsibilities**:
  - Traverses directory hierarchy upwards from the request buffer looking for `http-client.env.json`, `http-client.private.env.json`, or `kuba.yaml`.
  - Stores selected environments in `vim.g.KulalaProjectEnvironments` keyed by canonical project directory.
  - **Production Safeguard**: Filters candidate default choices to avoid accidentally selecting environments containing `prod` unless explicitly requested.
  - Provides `<leader>ke` picker via `vim.ui.select`.
  - Exposes hooks for Lualine to show `ENV <name>` with error styling on production environments.

### 2.4 Request Inspection Preview (`inspect.lua`)
* **File**: [lua/plugins/kulala/inspect.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/inspect.lua)
* **Responsibilities**:
  - Triggers via `<leader>ki`.
  - Resolves all template variables (`{{VAR}}`), system envs, and default headers without executing the HTTP call.
  - Displays the interpolated request in a non-focusable, rounded float centered on the cursor.
  - Automatically dismisses upon cursor movement, Insert mode entry, buffer leave, or after 15 seconds (minimizing exposure of sensitive authentication tokens).

### 2.5 Persistent Response Examples & Mocking (`examples.lua`)
* **File**: [lua/plugins/kulala/examples.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/examples.lua)
* **Responsibilities**:
  - Allows saving real API responses to disk as contract fixtures or mock data under `.kulala/examples/`.
  - `<leader>kd`: Prompts for an example name (e.g. `empty-state`, `unauthorized`), executes the current request, and stores:
    - `metadata.json`: Timestamp, status code, content-type, duration (omits secret headers and credentials).
    - `response.json` (or raw body).
  - `<leader>kv`: Opens a Snacks picker to browse and view saved examples across the project.
  - Displays virtual text indicator on request headers (`### RequestName  Examples: 2`) when fixtures exist.

### 2.6 GraphQL Engine & Schema Explorer (`graphql.lua`, `schema.lua`)
* **Files**: [lua/plugins/kulala/graphql.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/graphql.lua), [lua/plugins/kulala/schema.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/schema.lua)
* **Responsibilities**:
  - **Context Detection**: Uses Tree-sitter and AST checks to detect when cursor is inside a `GRAPHQL` block within an `.http` file.
  - **Schema Explorer (`<leader>ks`)**: Fuzzy-searchable picker listing all Query and Mutation root fields with live documentation, argument types, and child field previews.
  - **Hover Documentation (`K`)**: Parses introspection schema to show field types, nullable modifiers (`!`), and docstrings without making network calls.
  - **Blink.cmp Integration**: Feeds schema completions directly into the autocomplete popup when inside GraphQL operations or JSON variable blocks.

### 2.7 Request Lifecycle & Progress Notifications (`progress.lua`, `upstream.lua`)
* **Files**: [lua/plugins/kulala/progress.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/progress.lua), [lua/plugins/kulala/upstream.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/upstream.lua)
* **Responsibilities**:
  - Integrates with `fidget.nvim` to render an animated spinner with request method and title.
  - Tracks unique serial IDs per request to prevent out-of-order responses from corrupting progress indicators.
  - Handles manual cancellation (`<leader>kC`), terminating background processes immediately and preventing synthetic error alerts.

### 2.8 HTTP Document Formatter (`formatter.lua`)
* **File**: [lua/plugins/kulala/formatter.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/kulala/formatter.lua)
* **Responsibilities**:
  - Custom formatter registered with `conform.nvim`.
  - Normalizes HTTP verb lines, header capitalization, empty lines separating headers and payload, and recursively indents JSON and embedded GraphQL queries.

---

## 3. Full Keymap & Interaction Matrix

### HTTP Buffer Keymaps (Normal / Visual Mode)

| Keymap | Mode | Action | Detailed Behavior |
|---|---|---|---|
| `<leader>kr` | `n`, `v` | Run Request | Executes request block under cursor (or visually selected range) |
| `<leader>ka` | `n`, `v` | Run All Requests | Runs all requests in buffer sequentially |
| `<leader>kl` | `n` | Replay Last | Repeats the most recently executed request |
| `<leader>kC` | `n` | Cancel Request | Kills in-flight process, dismisses fidget, suppresses late errors |
| `<leader>kf` | `n` | Find Request | Snacks/Telescope picker to jump to named `###` block |
| `<leader>ke` | `n` | Select Environment | Interactive picker for project environments (`local`, `dev`, etc.) |
| `<leader>ki` | `n` | Inspect Request | Floating preview of fully interpolated request |
| `<leader>kc` | `n` | Copy as cURL | Copies resolved request as an executable `curl` command |
| `<leader>ko` | `n` | Open Latest Result | Focuses or re-opens the result window for current buffer |
| `<leader>kh` | `n` | Result History | Picker listing previous responses for current buffer |
| `<leader>kx` | `n` | Clear Results | Wipes all response history for current buffer |
| `<leader>kd` | `n` | Save Example | Runs current request and saves response fixture to disk |
| `<leader>kv` | `n` | Browse Examples | Picker to explore saved responses in `.kulala/examples/` |
| `<leader>kg` | `n` | Download Schema | Fetches and caches GraphQL introspection schema |
| `<leader>ks` | `n` | Search Schema | Interactive explorer for GraphQL queries and mutations |
| `<leader>k?` | `n` | GraphQL Health | Diagnoses GraphQL endpoint, schema status, and LSP readiness |
| `<leader>kn` | `n` | Next Request | Jumps cursor to the next `###` request block |
| `<leader>kp` | `n` | Prev Request | Jumps cursor to the previous `###` request block |
| `<C-Space>` | `i` | Completion | Triggers Blink autocomplete for HTTP headers, verbs, or GraphQL |

### Result Buffer Keymaps (`kulala_result` filetype)

| Keymap | Mode | Action | Detailed Behavior |
|---|---|---|---|
| `[b` | `n` | Previous Result | Cycles to older response in this buffer's history |
| `]b` | `n` | Next Result | Cycles to newer response in this buffer's history |
| `B` | `n` | View Body | Switches result pane display to Body only |
| `H` | `n` | View Headers | Switches result pane display to Headers only |
| `A` | `n` | View All | Displays both Headers and Body |
| `O` | `n` | View Script Output | Displays assertion logs / pre-request script logs |
| `S` | `n` | View Stats | Displays execution duration, status code, size |
| `<CR>` | `n` | Jump to Source | Moves cursor to the corresponding request in `.http` file |
| `q` | `n` | Close Window | Closes result split without destroying buffer history |
| `<leader>br` | `n` | Rename Result | Renames active history entry for easier reference |
| `<leader>bd` | `n` | Delete Result | Removes current result from history stack |
| `<leader>kd` | `n` | Save as Example | Saves current result as a persistent fixture |

---

## 4. External Plugin Integrations

The workflow has deep touchpoints across the entire editor configuration:

1. **Lualine ([lua/plugins/lualine.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lualine.lua#L101-L103))**:
   - Invokes `kulala_statusline.status` and `kulala_statusline.color`.
   - Displays `ENV <name>` when focused in `.http` buffers.
2. **Blink.cmp ([lua/plugins/lsp/completion.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lsp/completion.lua#L171-L186))**:
   - Declares `kulala_graphql` async completion provider.
   - Restricts default LSP and buffer word completion when cursor is inside embedded GraphQL context.
3. **LSP Attach ([lua/plugins/lsp/attach.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lsp/attach.lua#L54-L135))**:
   - Defers inlay hints for `kulala-core-lsp`.
   - Overrides standard `vim.lsp.buf.hover` with custom schema field doc viewer.
4. **Snacks Buffer Filtering ([lua/plugins/snacks/buffers.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/snacks/buffers.lua#L37))**:
   - Filters out `kulala_result` buffers from fuzzy buffer finders and tab bars.
5. **Notifications ([lua/core/notify.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/core/notify.lua#L59-L81))**:
   - Contains 20+ specialized notification definitions (`kulala_schema_*`, `kulala_result_*`, `kulala_example_*`).

---

## 5. Hurl Migration Blueprint

### 5.1 Format Comparison: `.http` vs `.hurl`

| Concept | JetBrains `.http` / Kulala | Hurl (`.hurl`) |
|---|---|---|
| **File Extension** | `.http`, `.rest` | `.hurl` |
| **Request Separator** | `### Request Name` | Blank lines or `# Comments` between entries |
| **Method & URL** | `GET https://api.com HTTP/1.1` | `GET https://api.com` |
| **Variables** | `{{VARIABLE_NAME}}` | `{{variable_name}}` |
| **Capturing Values** | JavaScript/Lua script: `client.global.set(...)` | Native DSL: `[Captures]` block |
| **Assertions / Tests** | JavaScript tests: `client.test(...)` | Native DSL: `[Asserts]` block |
| **GraphQL Support** | Dedicated `GRAPHQL` verb + embedded query | Standard `POST` with ````graphql body or JSON payload |

#### Example Comparison:

**Old `.http` (Kulala):**
```http
### Authenticate
POST {{API_URL}}/login HTTP/1.1
Content-Type: application/json

{
  "email": "user@example.com",
  "password": "{{PASSWORD}}"
}

> {%
  client.global.set("auth_token", response.body.token);
%}

### Get Profile
GET {{API_URL}}/me HTTP/1.1
Authorization: Bearer {{auth_token}}
```

**New `.hurl`:**
```hurl
# Authenticate
POST {{api_url}}/login
Content-Type: application/json
{
  "email": "user@example.com",
  "password": "{{password}}"
}
HTTP 200
[Captures]
auth_token: jsonpath "$.token"
[Asserts]
duration < 1000

# Get Profile
GET {{api_url}}/me
Authorization: Bearer {{auth_token}}
HTTP 200
[Asserts]
jsonpath "$.status" == "active"
```

---

### 5.2 Feature Parity & Translation Matrix

| Kulala Feature | Status in Hurl Workflow | Recommended Implementation Strategy |
|---|---|---|
| **Run Current Entry** | Native CLI capability | Pass `--to-entry <N>` or extract entry under cursor to temp file |
| **Run All Entries** | Native CLI capability | Run `hurl file.hurl` directly |
| **Variable Chaining** | Native & Superior | Handled automatically via `[Captures]` between entries |
| **Assertions / Tests** | Native & Superior | Handled automatically via `[Asserts]` (status, jsonpath, regex, xpath) |
| **Environment Selection** | Native via CLI args | Use `--variable-file <env-file>` or `--variables-file` |
| **Result Window & History** | Needs Neovim layer | Use [Overseer](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/overseer.lua) task runner, terminal split, or `hurl.nvim` |
| **Request Inspection** | Native CLI capability | Run `hurl --dry-run` or `hurl --verbose` |
| **GraphQL Introspection & Hover**| Not supported natively in Hurl | Retain separate `*.graphql` files with standard `graphql-lsp` |
| **cURL Conversion** | Native CLI capability | Run `hurl --curl` |

---

### 5.3 Recommended Architecture for Hurl in Neovim

```
lua/plugins/hurl/
├── init.lua          # Main plugin setup, autocommands, treesitter registration
├── runner.lua        # CLI execution engine (async via vim.system or Overseer)
├── environment.lua   # Discovery and selection of .env / hurl variable files
├── results.lua       # Clean split window showing output, response headers, and pass/fail assertions
└── keymaps.lua       # Keybindings (<leader>hr, <leader>ha, <leader>he, etc.)
```

#### Key Implementation Recommendations:
1. **Runner via [Overseer](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/overseer.lua)**:
   - Since Overseer is already configured in this repository, define an Overseer template for Hurl. This provides task retrying, logs, status notifications, and background execution out of the box with zero boilerplate.
2. **Environment Management**:
   - Standardize on `env/<name>.env` or `.env.<name>` containing key-value pairs (`api_url=https://...`).
   - Replicate the project-level persistence pattern from `environment.lua` so the selected environment shows in Lualine as `HURL [local]`.
3. **Keymap Namespace Transition**:
   - Migrate from `<leader>k*` to `<leader>h*` (e.g. `<leader>hr` for run, `<leader>ha` for run all, `<leader>he` for env select).

---

## 6. Decommissioning & Cleanup Checklist

When removing Kulala from this repository, clean up the following locations in order:

- [ ] **Directory Deletion**:
  - Remove `lua/plugins/kulala/` (all 15 modules).
  - Remove `tests/kulala_*.lua` (all 11 test suites).
- [ ] **Package Declarations**:
  - [lua/core/packages.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/core/packages.lua#L22): Remove `"kulala"` from package list and `kulala.nvim` spec.
- [ ] **Notification Registry**:
  - [lua/core/notify.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/core/notify.lua#L59-L81): Remove `kulala_*` notification keys.
- [ ] **Lualine Integration**:
  - [lua/plugins/lualine.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lualine.lua#L4): Remove `kulala_statusline` requirement and component from `lualine_x`.
- [ ] **LSP & Completion Integrations**:
  - [lua/plugins/lsp/completion.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lsp/completion.lua#L171-L186): Remove `kulala_graphql` Blink provider and filetype overrides.
  - [lua/plugins/lsp/attach.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/lsp/attach.lua#L54): Remove `kulala-core-lsp` inlay hint and hover hooks.
- [ ] **Snacks & Navigation**:
  - [lua/plugins/snacks/buffers.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/snacks/buffers.lua#L37): Remove `kulala_result` filter.
  - [lua/plugins/snacks/init.lua](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/lua/plugins/snacks/init.lua#L292): Remove `kulala_result` window lock handler.
- [ ] **Test Runner**:
  - [tests/run.sh](file:///home/onez/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim/tests/run.sh): Remove `tests/kulala_*.lua` entries from the test runner script.
- [ ] **Documentation**:
  - Update or archive `docs/kulala.md` once the Hurl workflow is active.
