# AGENTS.md: Neovim Configuration Guidance

## 1. ขอบเขต

ไฟล์นี้เป็นแนวทางสำหรับดูแล Neovim config ชุดนี้ ซึ่งรองรับ Neovim 0.12
ขึ้นไปและใช้ Lua, `vim.pack`, native LSP APIs และโครงสร้างแบบ modular

ลำดับแหล่งข้อมูลเมื่อข้อมูลขัดกัน:

1. เอกสารทางการของ Neovim หรือ plugin รุ่นที่ติดตั้งอยู่
2. โค้ดและ tests ใน repository
3. เอกสารใน `docs/`
4. ไฟล์นี้

ห้ามอ้างว่าอ่านเอกสารหรือรัน test แล้วหากยังไม่ได้ทำจริง เมื่อพฤติกรรมของ
plugin ไม่แน่นอน ให้ตรวจ help/README/source ของ revision ใน
`nvim-pack-lock.json`

## 2. หลักการทำงาน

- รักษาโครงสร้าง modular ใน `lua/core/`, `lua/languages/` และ `lua/plugins/`
- ใช้ `vim.pack` เป็น package manager หลัก เว้นแต่ผู้ใช้สั่งให้เปลี่ยน
- ใช้ native feature ก่อนเพิ่ม dependency หรือเขียน compatibility layer
- อย่าเพิ่ม plugin โดยไม่ได้รับความเห็นชอบจากผู้ใช้
- ตรวจว่า repository ของ plugin ยัง active และอ่าน migration notes ก่อนเพิ่ม
  หรืออัปเดต
- ใช้ LuaCATS สำหรับ public contracts และโครงสร้างข้อมูลที่ไม่ชัดเจน
- ใช้ `pcall` ที่ optional/external boundary ซึ่งมี fallback ที่มีความหมาย
  อย่าครอบทุก API call เพราะจะซ่อน programming errors
- งาน Git ที่ผู้ใช้เรียกจาก UI และอาจ scan/delete directory ขนาดใหญ่ เช่น
  worktree removal ต้องใช้ async process และคืน control ให้ event loop
- worktree picker status ต้องอ่านแบบ async และยกเลิก process ที่ยังทำงานเมื่อ
  picker ปิด; prune ต้องแสดง output จาก `--dry-run --verbose` ก่อน ยืนยันซ้ำ
  และห้ามเติม `--force` หรือเปลี่ยน expiration policy
- branch picker ต้อง reuse worktree status scanner เดียวกัน แสดง clean/dirty
  เฉพาะ branch ที่ attach กับ primary/linked worktree และห้ามสร้างสถานะสมมุติ
  ให้ local branch ที่ยังไม่ checkout หรือ remote-tracking branch; branch picker
  แสดง full branch name ก่อน metadata และ worktree picker ขึ้นด้วย branch ที่ย่อแบบเก็บหัว/ท้ายและจำกัดความกว้าง
  ก่อน metadata โดย worktree picker ห้ามแสดง primary ซ้ำทั้ง role กับชื่อ
  worktree; ทั้งสอง picker ใช้ `●` เป็น marker เดียวกันสำหรับรายการ active
- dashboard แสดงชื่อ current Git branch แบบเต็มเฉพาะ trusted attached branch
  โดย resolve แบบ async, omit ใน detached/non-Git/Safe Mode และ refresh เฉพาะ
  dashboard ที่ยังเปิดอยู่ ห้ามเพิ่ม synchronous Git process ใน startup/render path
- branch management ใน `<leader>gc` ต้องใช้ async argv, validate ref ก่อนสร้าง/
  rename, recheck modified buffers กับ dirty worktree ที่ execution boundary
  ก่อน create+checkout; delete อนุญาตเฉพาะ local branch ที่ไม่ current/attached
  โดยลอง `git branch -d` ก่อนเสมอ; ถ้าไม่ fully merged จึงอนุญาต `-D` เฉพาะ
  หลังแสดง unique commits, ยืนยันรอบสอง, สร้าง local recovery tag สำเร็จ และ
  recheck ว่า branch tip ไม่เปลี่ยน ห้าม force-delete โดยไม่มี archive หรือ
  ลบ remote branch; recovery จาก archive ต้อง list/create แบบ async, validate
  ชื่อ local branch, ห้าม overwrite branch เดิม และเก็บ recovery tag ไว้
- current-line blame ของ Gitsigns ต้องถือ Git object ที่ไม่มี `relpath` ระหว่าง
  checkout เป็น stale context และข้าม blame รอบนั้น โดยห้ามซ่อน error อื่น
- LSP document-highlight response ที่มาถึงหลัง buffer ถูก wipe ต้องตรวจ buffer
  validity ที่ handler boundary และทิ้งผลลัพธ์นั้น ห้ามปล่อย scheduled callback
  เรียก native highlight utility ด้วย buffer id ที่หมดอายุ
- custom actions ใน branch/worktree picker ใช้ Ctrl-only; worktree tab ใช้
  `<C-t>` ส่วน worktree add และ maintenance รวม
  เป็นเมนูเพื่อลดจำนวน keymap และห้าม
  นำ Meta mappings กลับมาโดยไม่ตรวจ terminal workflow; title ของ picker ต้อง
  สั้นและใช้ `?` เปิด contextual keymap help ได้ตรงจาก input/normal mode โดย
  แสดงเฉพาะ domain actions ของ branch/worktree แทน generic Snacks mappings
  ทั้งหมดหรือการเรียง action hints ไว้ใน title
- การ restore session ตอนสลับ worktree ต้องเป็น explicit, ผูกกับ canonical cwd
  เป้าหมาย, consume ก่อน project config และใช้ครั้งเดียว; Safe Mode ต้องทิ้ง
  request แทนการเก็บไว้ข้าม restart
- worktree picker ใช้ `<C-t>` เปิดหรือ focus trusted worktree ใน native tab
  ด้วย `tcd` โดย preserve relative cwd และห้ามเปลี่ยน global cwd; target ต้องมี
  trust identity แยก, Safe Mode ห้ามเปิด, และห้าม execute target project config
  ใน process เดิม Bufferline/buffer picker/picker resume ต้องแยกตาม tab root
  และ worktree ที่เปิดใน tab ห้าม remove; native tab ใช้ `[t`/`]t` สำหรับ
  previous/next และ Bufferline แสดง `primary`/worktree-name indicator, active highlight
  และ per-root modified `*` เมื่อมีหลาย tab;
  plugin-owned native tabs เช่น Diffview ต้องลงทะเบียนเป็น transient child ของ
  source workspace ตั้งแต่ `TabNewEntered`, inherit canonical root/cwd แต่ห้าม
  แสดงเป็น workspace indicator, ห้ามถูก workspace session serialize และ `[t`/`]t`
  ต้องข้าม transient tabs; Bufferline indicator ต้องใช้ public custom area เพื่อ
  render เฉพาะ workspace tabs และขณะอยู่ transient tab ให้ highlight parent
  workspace ส่วน Diffview action แต่ละชนิดต้องมี transient slot แยกต่อ parent/root,
  การแทน slot เดิมต้องเปิด view ใหม่สำเร็จก่อนปิดของเก่า, `<leader>gx` จาก parent
  ปิด child ที่ใช้ล่าสุดทีละอัน และห้าม focus/ปิด view ของอีก worktree; async
  action/picker ต้องมี cancellation owner แยกต่อ parent workspace และ `gf` จาก
  Diffview ต้องกลับไปเปิดไฟล์ใน parent ที่ลงทะเบียนไว้ ห้ามเลือก previous normal
  tab แบบ global;
  เมื่อ `:q` ปิด normal window สุดท้ายของ parent workspace ต้องปิด transient
  children ของ parent นั้นก่อน โดยห้ามแตะ child view ของ workspace อื่น และ
  `:q` ที่ปิดเพียง split เดียวต้องยังคง child ไว้
  การลบ buffer สุดท้ายของ tab ต้องใช้ root-owned scratch replacement และห้าม
  fallback ไปแสดง buffer จาก workspace tab อื่น; placeholder จาก `tabnew` ต้อง
  claim target root ทันที, ไม่แสดงข้าม tab, คง Bufferline ไว้แม้เปิดจาก dashboard
  และ cleanup เมื่อ real file buffer แรกเข้า tab; dashboard ของ worktree tab ต้อง
  reuse normal placeholder window ห้ามเปิดเป็น float/backdrop ที่ทิ้ง duplicate split;
  `:q`/`:quit`/`:qa`/`:wq` ต้องคง native window behavior เมื่อมีหลาย split แต่ก่อนปิด
  normal window สุดท้ายของ workspace tab ใดๆ (ทั้ง primary และ auxiliary) ต้อง block
  เมื่อมี modified buffer, active terminal (ที่มี active child process) หรือ
  pending/running Overseer task ของ root นั้น โดยไม่ throw Lua stack trace;
  คำสั่งที่มี bang (`:q!`, `:qa!`, `:wq!`, `:quit!`) ให้ bypass guard และบังคับปิดหรือออกจากโปรแกรมทันที;
  เมื่อผ่าน guard แล้วต้องบันทึก declarative JSON session แยกตาม canonical root
  แบบ private/atomic ก่อนปิด โดยเก็บเฉพาะ relative file paths, split topology,
  view/cursor และ tab-local cwd ห้ามเก็บ buffer contents หรือ overwrite snapshot
  เดิมด้วย dashboard/empty tab และห้าม persist/apply absolute window width/height
  ที่อาจแย่งพื้นที่ global statusline/cmdheight ของ UI ปัจจุบัน
  หลัง workspace tab สุดท้ายของ root ถูกปิด รวมถึง primary tab ต้อง cleanup
  clean buffers ก่อน โดยคง primary `owner_root` เป็น process identity แล้ว
  graceful-stop เฉพาะ LSP client ที่มี concrete root อยู่ภายใน workspace นั้น
  ไม่มี attached buffer และไม่ได้แชร์ workspace folder กับ root อื่น; rootless,
  shared, attached และ client ของ workspace tab ที่ยังเปิดอยู่ต้องคงไว้;
  dashboard `s`, `<leader>sr` และ
  `:WorkspaceSessionRestore` ต้องใช้ behavior เดียวกันทั้ง primary/auxiliary tab,
  validate trust/root/path traversal/symlink escape ก่อน restore ลงเฉพาะ tab
  ปัจจุบัน ห้ามสร้างหรือกู้ tab อื่น
- editor session ทั้งหมดต้องใช้ `core.workspace_session` แยกต่อ canonical
  workspace root; ห้ามนำ auto-session plugin หรือ cwd-owned Vim session กลับมา
  `<CR>`/`<C-o>` แบบ restart ต้อง save source root ก่อนเปลี่ยน cwd และ consume
  explicit target restore request เพียงครั้งเดียว ส่วน exit ต้อง save ทุก trusted
  workspace tab แยกกัน
- อย่า commit หรือ stage การเปลี่ยนแปลงโดยอัตโนมัติ เว้นแต่ผู้ใช้ร้องขอ
  เมื่อ commit ให้ทำเป็น atomic commit และรวม lockfile เมื่อ plugin เปลี่ยน
- รักษาการเปลี่ยนแปลงเดิมของผู้ใช้และอย่าแก้ไฟล์นอก scope

## 3. โครงสร้างปัจจุบัน

```text
.
├── .agents/Agents.md
├── docs/
│   ├── dependencies.md
│   ├── git-performance.md
│   ├── kulala.md
│   ├── upstream.md
│   └── verification.md
├── ftplugin/
├── init.lua
├── nvim-pack-lock.json
├── tests/
│   ├── run.sh
│   └── *.lua
└── lua/
    ├── core/
    │   ├── autocmds.lua
    │   ├── commands/
    │   ├── git/
    │   ├── keymaps/
    │   ├── notify.lua
    │   ├── options.lua
    │   └── ...
    ├── languages/
    │   ├── init.lua
    │   └── {language}.lua
    └── plugins/
        ├── snacks/
        ├── lsp/
        │   └── servers/
        ├── database/
        ├── kulala/
        ├── diffview/
        └── ...
```

ใช้ `rg --files` เป็น source of truth สำหรับรายการไฟล์ อย่าคัดลอกรายชื่อทุก
module มาไว้ในเอกสารเพราะจะ stale ง่าย

Owner ของ notification คือ `lua/core/notify.lua`; `lua/core/utils.lua`
เป็น compatibility façade เท่านั้น โค้ดใหม่ควร require owner โดยตรงเมื่อไม่มี
เหตุผลด้าน compatibility

## 4. Package management

- ประกาศ plugin ผ่าน `lua/core/packages.lua` ซึ่งเรียก `vim.pack.add()`
- `lua/core/packages.lua` เป็น source of truth เดียวของ plugin names, URLs,
  version ranges และ ownership; entrypoint modules ต้องเรียก
  `require("core.packages").add(group)` ณ loading boundary เดิม และห้ามประกาศ
  `vim.pack.add()` ตรงนอก registry
- เก็บ `nvim-pack-lock.json` ใน Git และห้ามแก้ lockfile ด้วยมือ
- Home Manager ต้องลิงก์ Neovim config ไป writable checkout ด้วย
  `config.lib.file.mkOutOfStoreSymlink` เพราะ native `vim.pack` เขียน lockfile
  ใน `stdpath("config")`; Nix hosts ใช้ checkout ที่
  `~/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim`
- `:PackageUpdate` / `:PackageUpdateForce` เป็น aliases ของ
  `:PackUpdate` / `:PackUpdateForce`
- หลังเปลี่ยน source/version ให้ใช้ `:PackUpdate` หรือ native `:packupdate`
  ตรวจ diff และ restart Neovim
- `PackChanged` hook ของ nvim-treesitter ต้องอัปเดต parsers ให้ตรง revision
- ค่า `version = vim.version.range("1")` ของ blink.cmp ตั้งใจใช้ release
  binaries บน platform ที่รองรับ
- `PackClean` เป็น destructive command ต้องตรวจรายการและขอ confirmation
  ก่อนลบ โดยอ่าน declared names จาก package registry แบบ deterministic

อ้างอิง: `docs/upstream.md`

## 5. Loading model

| ระยะ | Trigger | Modules |
|---|---|---|
| Startup | ระหว่างอ่าน `init.lua` | theme, Snacks, lualine, nvim-treesitter, core layout |
| First file / worktree progress | `BufReadPre`/`BufNewFile`, once, or worktree action | fidget |
| First file | `BufReadPre`/`BufNewFile`, once | conform, gitsigns, bufferline, LSP, treesitter-context, surround |
| Insert | `InsertEnter`, once | autopairs |
| Filetype | frontend/SQL/Markdown | colorizer, database tooling, render-markdown |
| HTTP path/on demand | matching `BufReadPre`/`BufNewFile` or scratchpad key | Kulala |
| Deferred | `VimEnter` | which-key |
| On demand | command/keymap wrapper | Diffview, Oil, Overseer, DAP |

nvim-treesitter `main` ไม่รองรับ lazy loading จึงต้องโหลดใน startup
อย่าย้ายกลับเข้า `LazyFileTooling` โดยไม่ตรวจ upstream migration notes

Lazy-loading เป็น optimization ไม่ใช่เป้าหมายในตัวเอง ให้ benchmark ด้วย
`nvim --startuptime` บนเครื่องเดียวกันและเทียบ regression กับ baseline ใน
`docs/verification.md`

## 6. LSP, Mason และ language registry

ใช้:

```lua
vim.lsp.config(server_name, opts)
vim.lsp.enable(server_name)
```

ห้ามใช้ legacy framework:

```lua
require("lspconfig")[server_name].setup(opts)
```

`vim.lsp.config()` และ `vim.lsp.enable()` เป็น native APIs ตั้งแต่ Neovim
0.11; config นี้กำหนด minimum เป็น 0.12 เพราะ plugin อื่น โดยเฉพาะ
nvim-treesitter main ต้องการ 0.12

Language module contract:

```lua
---@class LanguageConfig
---@field opt_in? boolean
---@field lsp? { servers: string[], mason?: string[] }
---@field dap? { mason?: string[] }
---@field formatters? table<string, any>
---@field treesitter? string[]
```

- เพิ่มภาษาใหม่ผ่าน `lua/languages/{language}.lua`
- server-specific overrides อยู่ใน `lua/plugins/lsp/servers/{server}.lua`
- `lsp.servers` ใช้ชื่อ native/lspconfig เช่น `rust_analyzer`
- `lsp.mason` ก็ใช้ชื่อ lspconfig เช่น `rust_analyzer` ไม่ใช่ชื่อ package
  `rust-analyzer`; mason-lspconfig ทำหน้าที่แปลงชื่อ
- formatter ใช้ project-local executable หรือ system `PATH` เพื่อให้ version
  ตรงกับ project; นี่เป็น repository policy ไม่ใช่ข้อจำกัดของ Mason
- JavaScript/TypeScript formatter overrides must use the actual buffer filetype,
  including unnamed buffers. Auto-detection selects Oxfmt only from its own
  configuration files, never from Oxlint configuration. ESLint discovery must
  include supported TypeScript flat-config filenames.
- JavaScript and TypeScript select one LSP per workspace. Auto mode uses
  `vtsls` with an installed legacy SDK and the native `tsc` LSP otherwise.
  Keep nvim-lspconfig's native compiler resolver and the workspace trust guard
  on both paths. `:TypeScriptLspSelect` overrides the choice for the session.
- `core.autoformat` owns format-on-save state and controls: `:FormatToggle` /
  `<leader>uf` for the current buffer and `:FormatToggleGlobal` / `<leader>uF`
  for the process-wide flag. Reuse the existing disable flags, report effective
  state, and never allow toggles to bypass workspace safety restrictions.
- `web.lua` เป็นเจ้าของ formatter และ parser ที่ใช้ร่วมกันของ CSS, SCSS และ
  HTML; `typescript.lua` เป็นเจ้าของเฉพาะ JavaScript/TypeScript, ส่วน JSON
  และ Markdown เป็นเจ้าของ formatter ของตัวเอง
- Tailwind เป็น opt-in เฉพาะ LSP และไม่เป็นเจ้าของ CSS parser; parser ที่จำเป็น
  ต่อ editor เช่น `regex` อยู่ใน `required_treesitter_parsers` ของ registry
  และรวมเฉพาะ aggregate ของ `PackLspInstall` แบบไม่มี target
- GraphQL และ Tailwind เป็น opt-in ผ่าน `vim.g.project_lsp_servers`
- GraphQL ใน `.graphql` ใช้ project GraphQL LSP; GraphQL ที่ฝังใน `.http`
  ใช้ Kulala built-in LSP อย่า attach ทั้งสอง client ทับ HTTP buffer
- embedded GraphQL completion ใน `.http`/`.rest` ต้องผ่าน
  `plugins.kulala.completion` ซึ่งใช้ Tree-sitter selection ancestry สร้าง
  synthetic probe; ปิด Blink LSP/buffer providers เฉพาะใน context นี้เพื่อ
  ป้องกัน upstream ส่ง fields ของ nested block ที่ปิดแล้ว ส่วน `K` ต้องใช้
  `plugins.kulala.graphql.hover()` จาก completion metadata ห้ามเรียก Kulala
  hover fallback เพราะอาจแสดง resolved authentication headers
- `plugins.kulala.results` แปลง response สำเร็จเป็น unlisted `kulala_result`
  buffers แยก UI history/active result ตาม source `.http` และ sync result pane
  เมื่อเข้า HTTP buffer; source ที่ยังไม่มี history ต้องไม่แสดง result pane และ
  เมื่อกลับ source ที่มี history ต้อง restore เพียง pane เดียวโดยไม่สะสม split
  ระหว่าง `A → B(no result) → A` พร้อมคง `winfixbuf` และ pane ownership guard
  บน result window โดยต้องล้าง stale intentional-release marker ทุกครั้งที่
  claim/reuse pane; bufferline/Snacks ต้องตรวจ `kulala_result` จาก filetype
  ก่อนตรวจ `winfixbuf` แล้วต้อง reuse window ที่แสดง source ของ result อยู่ก่อน
  แม้ editor window นั้นติด `winfixbuf` โดยปลดเฉพาะ editor; สร้าง split จาก
  source แบบไม่ trigger ownership autocmds เฉพาะเมื่อไม่มี editor window เพื่อ
  ไม่ให้ target buffer เข้า result pane, ไม่สร้าง pane ที่สาม และไม่ให้เกิด
  restore flicker/result split ซ้ำ อย่า partition หรือล้าง
  `kulala.db.global_data.responses` เพราะ response variables, chaining และ
  replay ของ upstream ยังพึ่ง global store นั้น
- `plugins.kulala.request_context` เป็น owner ของ durable pending-request
  identity และต้อง stamp source buffer/path ที่จับตอน `before_request` ลง
  response เมื่อ completion กลับมาโดยไม่ขึ้นกับลำดับ subscriber;
  `plugins.kulala.progress` ต้องเก็บ concurrent Fidget handle แยกต่อ context
  และ timeout ต้องปิดเฉพาะ progress UI ห้าม expire request ownership;
  `plugins.kulala.results` ต้องใช้ stamp นี้แทน global
  `kulala.db.current_buffer`, เก็บ result ตาม source เดิม และ auto-open เฉพาะ
  เมื่อ source นั้น active; late response ของ A ต้องปิด transient upstream UI
  และ re-assert managed result ของ B เพื่อไม่ให้ A แสดงบน B แม้ชั่วคราว
- `plugins.kulala.environment` ต้องเก็บ selection ตาม environment/project root
  ใน `vim.g.KulalaProjectEnvironments`, แชร์ระหว่าง request buffers ใต้ root
  เดียวกันและแยก project/subproject ออกจากกัน ต้อง validate persisted/default
  selection กับ catalog แบบ async; fallback ต้องเลือก default ที่มีจริง แล้ว
  เลือก non-production ก่อน และทุก environment-sensitive command ต้องใช้
  `with_active()` เพื่อ activate source buffer ก่อนเรียก upstream ห้ามให้
  lualine แสดงชื่อ stale
- `plugins.kulala.examples` เป็น owner ของ repo-local named response examples ใต้
  `<project-root>/.kulala/examples`; `<leader>kx` ต้อง arm ชื่อก่อน run แล้ว bind
  กับ context ID ที่สร้างใน `plugins.kulala.progress` เพื่อรองรับ concurrent/
  out-of-order responses ห้ามหา response จาก current buffer หรือ latest result
  Metadata ห้ามเก็บ resolved URL, request body, request/response headers หรือ
  secrets; body แยกเป็น JSON/text, เขียนแบบ atomic และ full viewer ต้องเป็น
  read-only unlisted `kulala_example` ที่ไม่แทน result pane ส่วน `<leader>kv`
  ต้องค้นเฉพาะ project/environment root ปัจจุบัน
- Kulala `debug` ต้องอยู่ที่ numeric level `2` เพื่อคง warning/error และไม่ให้
  routine info เช่น `Loading environments…` ค้างใน command line ใต้ statusline
- internal Kulala modules (`kulala.ui.env_manager`, Markdown formatter,
  transient response UI) ต้องถูกเรียกผ่าน `plugins.kulala.upstream` เท่านั้น
  เพื่อให้ upgrade compatibility มี boundary เดียว; feature modules ใช้ public
  API โดยตรงได้เมื่อเป็น documented contract
- `plugins.kulala.inspect` ต้องแสดง resolved request เป็น non-focusable preview,
  ปิดเมื่อ source cursor ขยับ/เข้า insert/ออกจาก buffer หรือ window และ timeout
  ภายใน 15 วินาที เพราะ content อาจมี resolved secrets
- PostgreSQL LSP ถูกติดตั้งผ่าน Mason แต่เริ่มแบบ dynamic หลัง database
  tooling เชื่อมต่อ

## 7. Treesitter และ external dependencies

nvim-treesitter main ต้องใช้:

- Neovim 0.12+
- `tree-sitter` CLI 0.26.1+
- C compiler
- `curl` และ `tar`

ดังนั้น config นี้ไม่ใช่ compiler-free แม้ blink.cmp จะใช้ prebuilt binary ได้
ดู dependency อื่นทั้งหมดใน `docs/dependencies.md`

## 8. Providers และ project-local config

- ปิด Node, Perl, Python และ Ruby providers ได้เมื่อ workflow นี้ไม่ใช้
  remote plugins ของ provider เหล่านั้น
- การปิด provider เป็น feature tradeoff ไม่ใช่ universal best practice
  หากเพิ่ม plugin ที่ต้องใช้ provider ให้เปิดเฉพาะ provider นั้นและตั้ง host
  executable ตามเอกสาร Neovim
- native `exrc` ถูกปิดเพื่อไม่ให้ View action แทน editor buffer;
  `core.project_config` ต้องค้นหา `.nvim.lua`/`.nvimrc`/`.exrc` ตาม native
  upward order, โหลดเฉพาะ content hash ที่ตรง standard Neovim trust database
  ก่อน plugin setup และแสดงไฟล์ unknown/changed ใน unlisted scratch float
  หลัง UI พร้อม ห้ามใช้ `:edit`/`bufload`, trigger filetype/modeline หรือ trust
  ด้วย path; action allow ต้องใช้ `vim.secure.trust({ bufnr = ... })` กับ bytes
  ที่แสดงจริงแล้ว restart ส่วน deny/remove/manual `:trust` ต้องยังใช้ database
  มาตรฐานร่วมกัน
- `core.workspace_security` ต้อง classify canonical workspace ก่อน
  project-triggered tooling ทุกชนิด; linked worktree ต้องมี trust แยกจาก
  primary checkout และ unknown workspace ต้องไม่เริ่ม LSP, Tree-sitter,
  Gitsigns, formatter, terminal, DAP/task, HTTP/DB หรือ Git tooling; fresh
  launch ที่มี explicit file ต้องใช้ workspace ของ file แม้ cwd อยู่ใน Git
  workspace อื่นและ register cwd alignment จาก boundary แรกให้ทำที่
  `BufReadPost` ก่อน file tooling attach ส่วน
  config-managed restart ต้องใช้ cwd ใหม่และ consume restart marker ก่อน
  plugin setup; validated linked-worktree `COMMIT_EDITMSG` fresh launch
  ต้องคง worktree cwd
- การเปลี่ยน cwd ไป workspace อื่นต้องผ่าน restart boundary เพื่อไม่ให้
  tooling ของ workspace เดิม attach กับ workspace ใหม่ ส่วน file search/grep
  และการแก้ไขไฟล์พื้นฐานต้องยังใช้ได้ใน Safe Mode
- ใช้ `core.workspace_path` สำหรับ canonical path และ UNC share ของ workspace
  คำสั่ง trust ต้องใช้ root ของแท็บปัจจุบัน เมื่อปฏิเสธการเปลี่ยน cwd ให้คืน
  global, tab และ window cwd ใน `DirChanged` ก่อนปลั๊กอินอ่านค่า การค้นหา
  `.db` ต้องรวม root ของ SQL buffer และตรวจว่าไฟล์จริงอยู่ใน workspace เดียวกัน
- การเปิด file ที่ resolve ไปคนละ workspace ต้อง quarantine ตั้งแต่
  `BufReadPre` ก่อน tooling autocmd, ทำเป็น unlisted `nofile`, ลบจาก outer
  Neovim แล้วเปิด nested Neovim process ใน floating terminal ที่ cwd ของ
  workspace เป้าหมาย เพื่อไม่ให้ cwd/buffer/workspace session ของ outer process
  เปลี่ยน และห้าม throw Lua error ให้ผู้ใช้เห็น stack trace; `DirChangedPre`
  ต้อง save source session ก่อนเปลี่ยน cwd และ modified buffers ต้อง block
  การเปลี่ยน cwd; canonical path ใต้ private process-scoped `stdpath("run")`
  เป็น internal artifact ไม่ใช่ workspace transition สำหรับไฟล์ชั่วคราวที่
  config/plugin เป็นเจ้าของ แต่ต้อง resolve existing symlink ก่อนตรวจเพื่อ
  ไม่ให้ symlink ที่ชี้ออกนอก runtime bypass boundary; `COMMIT_EDITMSG` ของ
  linked worktree อนุญาตเฉพาะเมื่อ `.git` pointer และ reverse `gitdir` pointer
  ตรงกัน พร้อมปิด project tooling/modeline/EditorConfig และต้องไม่อนุญาตไฟล์
  อื่นใน external gitdir; database result ปกติ
  เป็น unlisted `nofile` buffer และต้องไม่สร้าง result file
- persistent trust update ต้อง lock, re-read และ atomic replace เพื่อไม่ให้
  Neovim หลาย instance ทำ lost update; session-only trust ต้องใช้ single-use
  grant ที่ consume และล้างจาก environment ก่อน plugin setup
- workspace trust เป็น path-based policy ไม่ใช่ content hash และไม่ใช่ OS
  sandbox; `.nvim.lua` ยังคงใช้ native content-hash trust แยกอีกชั้น

อย่าตั้งเป้าให้ `:checkhealth` ไม่มี warning 100% เพราะ optional UI/image/tmux
checks และ lazy-loaded pluginsขึ้นกับ environment ให้แยก core failure ออกจาก
optional-feature warning

## 9. UI, keymaps และ notifications

- ระบบ theme อยู่ใน `lua/core/theme/`: `providers.lua`/`onedark.lua` เป็นเจ้าของ
  palette และ `highlights.lua` เป็นเจ้าของ shared UI highlights;
  `lua/plugins/theme.lua` เป็น startup entrypoint เท่านั้น ดู `docs/themes.md`
- UI consumers ใช้ semantic palette หรือ shared highlight references ห้าม cache
  สี OneDark; เปลี่ยนผ่าน native ColorScheme ต้อง refresh โดยไม่ eager-load plugins
- `<leader>ft`/`:Theme` preview แล้ว confirm จึงบันทึก global preference;
  cancel คืนค่าเดิมและ native `:colorscheme` ไม่บันทึก ใช้ isolated state path ใน tests
- keymap ที่เป็น config ส่วนตัวใช้ `vim.keymap.set()` พร้อม `desc`
- Python environment ใช้ `plugins.python.environment` เป็น owner เดียว;
  `<leader>cv` / `:PythonEnvSelect` จำ existing venv ต่อ canonical workspace root
  แบบ private/atomic JSON, reset กลับ inherited PATH, ห้ามเปลี่ยน global env
  หรือสร้าง/install venv; Basedpyright, Python DAP และ Python Overseer templates
  ใช้ resolver ร่วมกัน โดยงานที่สร้างแล้วคง interpreter เดิมและ Safe Mode ต้อง block
- Python statusbar ใช้ `plugins.python.statusline` แสดง effective environment
  เฉพาะ normal Python buffers; refresh จาก editor events / `PythonEnvChanged`
  ห้าม resolve state, เรียก process หรือแจ้ง notification ใน redraw path
- inherited PATH ต้องมาก่อน Mason; Mason setup ใช้ `PATH = "skip"` เพราะ LSP
  entrypoint append fallback ให้แล้ว Python debugpy เตรียมจากภายนอก ไม่ auto-install
- Overseer `<leader>ta` ต้องแสดงแต่ละ task instance รวมชื่อซ้ำพร้อม ID/status;
  default tasks ต้องเปิด list/output dock เมื่อเริ่มรันผ่าน native `open_output`
  โดยคง editor focus และ reuse dock เดิม;
  `<leader>tx` และ `X` ใน task list ล้างเฉพาะ completed history โดยคง pending/
  running tasks; ใช้ `task_list.keymaps` ของ upstream แทน legacy `bindings`
- ตรวจ duplicate/conflict ใน mode และ scope ที่เกี่ยวข้อง; ไม่จำเป็นต้องใช้
  `<Plug>` สำหรับทุก personal-config mapping
- `<leader>bo` ต้องปิดเฉพาะ normal buffer อื่นที่ไม่ pin, ไม่ modified และอยู่
  ใน workspace ปัจจุบัน โดยคง current buffer, pinned/modified buffer, result
  buffer และ buffer ของ workspace อื่นไว้ ส่วน `<leader>bd` ยังคงใช้ลบ pinned
  buffer แบบเจาะจงได้
- `<leader><leader>` ต้องเลือกเฉพาะ listed buffer ใน workspace ปัจจุบัน,
  เก็บ alternate-buffer history แยกต่อ split โดย split ใหม่เริ่มจาก buffer
  ที่แสดงอยู่โดยไม่รับ previous history จาก split ต้นทาง และ history ต้องลืม
  buffer เมื่อ `BufDelete`/`BufWipeout` เพื่อห้ามเปิด buffer ที่ `<leader>bd`
  ลบแล้วแต่ Neovim ยังเก็บ buffer id ไว้
- `<leader>fb` ต้องคงลำดับเดียวกับ Bufferline และแสดง `[P]` สำหรับ pinned,
  `[+]` สำหรับ buffer ที่แก้แล้วยังไม่ save และ Git `XY` status สำหรับไฟล์ที่
  เปลี่ยนบน disk; การอ่าน Git status ต้องเป็น async/cancellable และ Safe Mode
  ต้องยังเปิด buffer picker ได้โดยไม่เรียก Git
- Database tooling ใช้ `<leader>re` เปลี่ยน environment และ result buffer ใช้
  `<leader>bd` ลบ in-memory result; history อยู่เฉพาะ process และไม่มี result
  file บน disk; `<leader>yc`/`<leader>yj` yank current/selected rows เป็น
  CSV/JSON และอย่านำ legacy `<leader>rs` หรือ `<leader>rq` กลับมา;
  query/export/EXPLAIN/metadata/connection test ต้องผ่าน bounded runner เดียวกัน,
  query/export/EXPLAIN ไม่มี deadline และหยุดด้วย manual cancel/output limit
  ส่วน metadata/connection probe ต้องมี timeout สั้น,
  password ห้ามอยู่ใน argv/environment และ credential file ชั่วคราวต้องสร้าง
  เป็น `0600` แล้ว cleanup ทุก terminal path; `<leader>rk` ยกเลิก process ได้,
  concurrent query/EXPLAIN ต้องจอง result sequence ตอนเริ่มและเก็บ history ตาม
  launch order ห้ามให้ late older result แย่ง active pane จาก request ที่ใหม่กว่า,
  production guard ต้องตรวจ profile/service/URL ที่ execution boundary และ
  `EXPLAIN ANALYZE` ต้องปฏิเสธ SQL ที่ไม่ใช่ read-only แบบ conservative
- หลีกเลี่ยงการ override global API ด้วย logic ของ plugin เฉพาะ domain
- `plugins.diffview.review` เป็น owner ของ persistent reviewed-file state;
  identity ต้องแยกตาม Git common directory, branch และ comparison ส่วน
  reviewed mark ต้อง validate จาก per-entry Git endpoint fingerprint
  (path/status/blob/mode) ทุกครั้งที่เปิด view และเมื่อ Diffview emit
  `files_updated` เพื่อให้ unrelated commit คง mark เดิม แต่ diff ที่เปลี่ยน,
  file ใหม่ หรือ rename ไม่รับ stale mark; state อยู่ใต้ `stdpath("state")`
  แบบ `0600`, update ด้วย lock + atomic replace และห้ามเก็บ file contents
  หรือ patch
- Diffview source-highlight refresh must publish its base revision only after
  the matching rename map is ready, so a toggle during refresh cannot cache a
  renamed file against an empty base. Keep regression coverage for this ordering.
- ข้อความผู้ใช้ที่ใช้ซ้ำลงทะเบียนใน `core.notify.messages`
- raw error detail จาก external process ส่งเป็น argument ให้ notification
  owner ได้ ไม่ต้องลงทะเบียนข้อความ dynamic ทุกค่า

Custom Snacks resume เป็นข้อยกเว้นจาก native-first rule เพราะต้องเก็บ static
finder items เพื่อ resume ทันที ขณะที่ live picker ต้องรัน finder ใหม่
implementation นี้พึ่งพา Snacks internals จึงต้องมี regression tests สำหรับ
static caching, live non-caching, cursor restoration และ clear-search behavior

## 10. Session management

`core.workspace_session` เป็น owner เดียวของ editor sessions ทั้ง primary
และ auxiliary worktree tabs ใช้ declarative JSON ที่ไม่มี Ex commands และเก็บ
ทั้ง visible split layout และ listed regular file buffers ใต้ canonical root;
hidden buffers ต้อง restore กลับเป็น loaded/listed เพื่อให้กลับเข้า Bufferline
โดยไม่สร้าง window เพิ่ม และ Bufferline pins ต้อง persist ด้วย relative path
พร้อม restore แบบ exact เฉพาะ buffers ของ workspace นั้น ส่วน unnamed, terminal, Kulala, database results, picker
และ plugin `nofile` buffers ต้องถูก omit โดยไม่ต้องปิดหรือ mutate ระหว่าง save
Dashboard/empty tab ต้องรักษา snapshot ที่มีประโยชน์เดิม และ schema ใหม่ต้องยัง
อ่าน layout-only session version 1 กับ buffer-list session version 2 ได้ โดย
legacy restore ต้องไม่เขียนทับ process-local pin state

Restore ต้องข้ามไฟล์ที่กลายเป็นส่วนของ Git checkout ย่อยก่อนเรียก `bufload`
และใช้ workspace root แทน cwd ที่อยู่ใน checkout นั้น
Restore ต้อง preflight state ทั้งก้อนก่อนเปลี่ยน UI, refuse modified buffers,
running terminals และ active Overseer tasks, restore nested splits/cursor/view/cwd
ลง current tab เท่านั้น และห้ามแตะ tab อื่น; relative file ที่หายหลังสลับ branch
ต้อง skip พร้อม collapse layout, hidden/pinned path ที่หายต้อง omit, cwd ที่หาย
ต้อง fallback ไป canonical root และถ้าไม่มี saved file เหลือเลยต้องคง UI ปัจจุบัน
โดยห้ามสร้าง empty buffer แทน แต่ traversal, absolute path, malformed state และ
symlink escape ต้องยัง block ทั้ง restore Runtime globals/history ของ Kulala และ
database ยังคงเป็น state แยกจาก editor session

## 11. Definition of Done

ก่อนส่งมอบการเปลี่ยนแปลง:

1. รัน `./tests/run.sh`
2. รัน `git diff --check`
3. รัน headless startup smoke test
4. เพิ่ม regression test เมื่อแก้ bug หรือ behavior ที่เคยพัง
5. ตรวจ `nvim-pack-lock.json` เมื่อ plugin source/version เปลี่ยน
6. รัน `:checkhealth` แบบ interactive เมื่อเปลี่ยน package, LSP, Treesitter,
   provider หรือ external dependency
7. benchmark startup เมื่อเปลี่ยน loading path; เทียบกับ baseline บน
   environment เดียวกัน
8. อัปเดต `docs/` และไฟล์นี้เมื่อ architecture/contract เปลี่ยน

Tests ปัจจุบันเป็น integration/characterization tests บน plugin revisions ที่
ติดตั้งอยู่ ไม่ได้พิสูจน์ fresh install, network installation, real-project LSP
attach, formatter, DAP หรือทุก interactive workflow โดยอัตโนมัติ ห้ามสรุปว่า
config “สมบูรณ์และไม่ต้องปรับอีก” จาก checklist เพียงอย่างเดียว
